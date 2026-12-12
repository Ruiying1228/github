#!/usr/bin/env python3
"""Check rendered media parameters and extract review evidence; never certify perceptual sync."""
import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

from inspect_media import describe, number, run_command
from validate_timeline import load_timeline, validate


def review_frames(t):
    total = t['durationInFrames']
    frames = {0, total // 2, total - 1}
    for track in ('segments', 'overlays', 'highlights', 'chapters'):
        for item in t.get(track, []):
            start, end = item['from'], item['from'] + item['durationInFrames']
            frames.update((max(0, start - 1), start, min(total - 1, start + 6),
                           (start + end) // 2, end - 1, min(total - 1, end)))
    # Ensure at least one captioned frame is selected, preferring the longest text.
    for c in sorted(t.get('captions', []), key=lambda c: len(c['text']), reverse=True)[:3]:
        frames.add(min(total - 1, round((c['startMs'] + c['endMs']) / 2000 * t['fps'])))
    return sorted(f for f in frames if 0 <= f < total)


def spread(values, limit):
    if len(values) <= limit:
        return values
    if limit == 1:
        return [values[0]]
    return [values[round(i * (len(values) - 1) / (limit - 1))] for i in range(limit)]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('video', type=Path)
    parser.add_argument('--timeline', type=Path, required=True)
    parser.add_argument('--out-dir', type=Path, required=True)
    parser.add_argument('--ffprobe-cmd', default='ffprobe')
    parser.add_argument('--ffmpeg-cmd', default='ffmpeg')
    parser.add_argument('--max-stills', type=int, default=24)
    parser.add_argument('--max-clips', type=int, default=8)
    args = parser.parse_args()
    if min(args.max_stills, args.max_clips) < 1:
        parser.error('Evidence limits must be positive')
    report = {'automatedErrors': [], 'warnings': [], 'stills': [], 'clips': [],
              'manualReview': {k: 'pending' for k in ('captionTextAndTiming', 'layoutAndCrop',
                                'materialRelevance', 'lipSyncAndCutContinuity', 'audioListening')}}
    args.out_dir.mkdir(parents=True, exist_ok=True)
    video = args.video.resolve()
    # Never permit generated evidence to overwrite an input.
    if video.parent == args.out_dir.resolve() or args.timeline.resolve().parent == args.out_dir.resolve():
        parser.error('--out-dir must be a separate evidence directory')
    try:
        t = load_timeline(args.timeline)
        errors, warnings = validate(t)
        if errors:
            raise ValueError('Invalid timeline: ' + '; '.join(errors))
        report['warnings'].extend(warnings)
        media = describe(video, args.ffprobe_cmd)
        report['media'] = media
        streams = media['probe'].get('streams', [])
        vs = next((s for s in streams if s.get('codec_type') == 'video'), {})
        aus = next((s for s in streams if s.get('codec_type') == 'audio'), {})
        expected = t['durationInFrames'] / t['fps']
        report['expectedDurationSeconds'] = expected
        checks = [
            (media['type'] == 'video', 'Output must contain video'),
            (media['width'] == t['width'] and media['height'] == t['height'], 'Output dimensions mismatch'),
            (media['fps'] is not None and abs(media['fps'] - t['fps']) < 0.02, 'Output fps mismatch'),
            (media['videoCodec'] == 'h264', 'Expected H.264 video'),
            (media['audioCodec'] == 'aac', 'Expected AAC audio'),
            (vs.get('pix_fmt') in ('yuv420p', 'yuvj420p'), 'Expected 8-bit YUV 4:2:0 pixel format'),
            (media['durationSeconds'] is not None and abs(media['durationSeconds'] - expected) <= max(2 / t['fps'], 0.08),
             'Video duration differs from timeline'),
        ]
        for passed, message in checks:
            if not passed:
                report['automatedErrors'].append(message)
        if aus:
            vd, ad = number(vs.get('duration')), number(aus.get('duration'))
            vo, ao = number(vs.get('start_time'), 0), number(aus.get('start_time'), 0)
            report['streamTiming'] = {'videoStart': vo, 'audioStart': ao,
                                     'videoDuration': vd, 'audioDuration': ad}
            if abs(vo - ao) > 0.08:
                report['automatedErrors'].append('Audio/video start timestamps differ by more than 80ms')
            if vd is not None and ad is not None and abs(vd - ad) > max(0.12, 2 / t['fps']):
                report['automatedErrors'].append('Audio/video stream durations differ unexpectedly')
        all_frames = review_frames(t)
        frames = spread(all_frames, args.max_stills)
        report['omittedStillFrames'] = sorted(set(all_frames) - set(frames))
        for frame in frames:
            target = args.out_dir / f'frame-{frame:08}.png'
            run_command(args.ffmpeg_cmd, ['-hide_banner', '-loglevel', 'error', '-y', '-ss', frame / t['fps'],
                        '-i', video, '-frames:v', '1', target], timeout=120)
            if not target.is_file():
                raise RuntimeError(f'No extracted frame at {frame}')
            report['stills'].append({'frame': frame, 'seconds': frame / t['fps'], 'path': str(target.resolve())})
        boundaries = sorted({0, max(0, t['durationInFrames'] - round(t['fps']))} |
                            {i['from'] for key in ('segments', 'overlays') for i in t.get(key, [])} |
                            {i['from'] + i['durationInFrames'] for i in t.get('overlays', [])
                             if i['from'] + i['durationInFrames'] < t['durationInFrames']})
        chosen = spread(boundaries, args.max_clips)
        report['omittedClipBoundaryFrames'] = sorted(set(boundaries) - set(chosen))
        for frame in chosen:
            start = max(0, frame / t['fps'] - 0.6)
            duration = min(2.0, expected - start)
            target = args.out_dir / f'clip-{frame:08}.mp4'
            run_command(args.ffmpeg_cmd, ['-hide_banner', '-loglevel', 'error', '-y', '-ss', start,
                        '-i', video, '-t', duration, '-c:v', 'libx264', '-pix_fmt', 'yuv420p',
                        '-c:a', 'aac', target], timeout=180)
            report['clips'].append({'boundaryFrame': frame, 'startSeconds': start,
                                    'durationSeconds': duration, 'path': str(target.resolve())})
        if media['hasAudio']:
            wav = args.out_dir / 'review-audio.wav'
            run_command(args.ffmpeg_cmd, ['-hide_banner', '-loglevel', 'error', '-y', '-i', video,
                        '-vn', '-ar', '16000', '-ac', '1', wav], timeout=600)
            report['reviewAudio'] = str(wav.resolve())
        # Remotion's bundled FFmpeg intentionally omits some optional filters.
        available = run_command(args.ffmpeg_cmd, ['-hide_banner', '-filters'])
        filter_text = available.stdout + available.stderr
        filters, enabled = [], []
        for name, flag, expr, needed in (
            ('blackdetect', '-vf', 'blackdetect=d=0.1:pix_th=0.1', True),
            ('silencedetect', '-af', 'silencedetect=noise=-45dB:d=0.5', media['hasAudio']),
        ):
            if needed and re.search(r'\b' + name + r'\b', filter_text):
                filters += [flag, expr]
                enabled.append(name)
            elif needed:
                report['warnings'].append(name + ' unavailable in this FFmpeg; inspect manually')
        report['detectionFiltersUsed'] = enabled
        lines = []
        if filters:
            detection = run_command(args.ffmpeg_cmd, ['-hide_banner', '-i', video, *filters,
                                    '-c:v', 'rawvideo', '-c:a', 'pcm_s16le', '-f', 'null', '-'], timeout=1800)
            lines = [s for s in detection.stderr.splitlines() if 'black_start:' in s or 'silence_' in s]
        report['detectionFlags'] = lines
        if lines:
            report['warnings'].append('Black/silent intervals detected; review whether intentional')
        report['automatedPassed'] = not report['automatedErrors']
        report['overallStatus'] = 'needs_manual_review' if report['automatedPassed'] else 'failed'
    except (RuntimeError, ValueError, OSError, subprocess.TimeoutExpired, TypeError) as exc:
        report['automatedErrors'].append(str(exc))
        report['automatedPassed'] = False
        report['overallStatus'] = 'failed'
    target = args.out_dir / 'report.json'
    target.write_text(json.dumps(report, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    print(json.dumps({'status': report['overallStatus'], 'errors': report['automatedErrors'],
                      'warnings': report['warnings'], 'report': str(target.resolve())}, ensure_ascii=False, indent=2))
    return 0 if report['automatedPassed'] else 1


if __name__ == '__main__':
    sys.exit(main())
