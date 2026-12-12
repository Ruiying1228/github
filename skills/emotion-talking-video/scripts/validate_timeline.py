#!/usr/bin/env python3
"""Validate edit timing, local references and caption data; optionally export SRT."""
import argparse
import json
import math
import sys
from pathlib import Path, PurePosixPath


def numeric(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)


def integer(value, minimum=0):
    return isinstance(value, int) and not isinstance(value, bool) and value >= minimum


def load_timeline(path):
    data = json.loads(Path(path).read_text(encoding='utf-8'))
    if not isinstance(data, dict):
        raise ValueError('Timeline must be a JSON object')
    result = data.get('timeline', data)
    if not isinstance(result, dict):
        raise ValueError('timeline must be an object')
    return result


def validate(t, public_dir=None):
    errors, warnings = [], []
    def error(text):
        errors.append(text)
    for name in ('width', 'height'):
        if not integer(t.get(name), 2) or t[name] % 2:
            error(name + ' must be a positive even integer')
    fps, total = t.get('fps'), t.get('durationInFrames')
    if not numeric(fps) or not 1 <= fps <= 120:
        error('fps must be between 1 and 120')
    if not integer(total, 1):
        error('durationInFrames must be a positive integer')
    if not integer(t.get('version'), 1) or t['version'] != 1:
        error('version must be 1')
    if errors:
        return errors, warnings
    for name in ('segments', 'overlays', 'captions', 'highlights', 'chapters'):
        if name not in t:
            errors.append(name + ': list required (use [] when empty)')
    milliseconds = total / fps * 1000
    assets = t.get('assets')
    if not isinstance(assets, dict) or not assets:
        return ['assets must be a nonempty object'], warnings

    def check_path(src, label):
        if not isinstance(src, str) or not src or '\\' in src or ':' in src or '?' in src or '#' in src:
            error(label + ': src must be a public-relative path without URL/query/fragment')
            return
        p = PurePosixPath(src)
        if p.is_absolute() or '..' in p.parts or str(p) == '.':
            error(label + ': path escapes public directory')
            return
        if public_dir:
            root = Path(public_dir).resolve()
            file = (root / src).resolve()
            if root not in file.parents or not file.is_file():
                error(label + ': file missing or outside public: ' + src)

    for asset_id, asset in assets.items():
        if not isinstance(asset, dict):
            error(str(asset_id) + ': asset must be an object')
            continue
        check_path(asset.get('src'), str(asset_id))
        if asset.get('type') not in ('video', 'image', 'audio'):
            error(str(asset_id) + ': unsupported type')
        if asset.get('type') in ('video', 'audio'):
            if not numeric(asset.get('durationSeconds')) or asset['durationSeconds'] <= 0:
                error(str(asset_id) + ': measured durationSeconds required')
            if not isinstance(asset.get('hasAudio'), bool):
                error(str(asset_id) + ': measured boolean hasAudio required')
    font = t.get('font')
    if font is not None:
        if not isinstance(font, dict) or not isinstance(font.get('family'), str) or not font['family'].strip():
            error('font requires a nonempty family')
        elif font.get('src') is not None:
            check_path(font['src'], 'font')

    def collection(name, required=False, continuous=False):
        values = t.get(name, [])
        if not isinstance(values, list) or (required and not values):
            error(name + ': must be ' + ('a nonempty list' if required else 'a list'))
            return []
        cursor, ids, good = 0, set(), []
        for i, item in enumerate(values):
            label = f'{name}[{i}]'
            if not isinstance(item, dict):
                error(label + ': must be an object')
                continue
            item_id = item.get('id')
            if not isinstance(item_id, str) or not item_id or item_id in ids:
                error(label + ': id must be nonempty and unique in its track')
            else:
                ids.add(item_id)
            start, length = item.get('from'), item.get('durationInFrames')
            if not integer(start) or not integer(length, 1):
                error(label + ': from / durationInFrames invalid')
                continue
            if start < cursor or (continuous and start != cursor):
                error(label + ': intervals overlap, are unsorted or leave a gap')
            if start + length > total:
                error(label + ': exceeds composition')
            cursor = start + length
            good.append(item)
        if continuous and values and cursor != total:
            error(name + ': must cover entire composition')
        return good

    segments = collection('segments', required=True, continuous=True)
    overlays = collection('overlays')
    highlights = collection('highlights')
    chapters = collection('chapters', continuous=True)
    for track, items in (('segments', segments), ('overlays', overlays)):
        for item in items:
            label = track + '/' + str(item.get('id'))
            asset_id = item.get('assetId')
            asset = assets.get(asset_id) if isinstance(asset_id, str) else None
            if not isinstance(asset, dict):
                error(label + ': unknown assetId')
                continue
            if track == 'segments' and (asset.get('type') != 'video' or asset.get('hasAudio') is not True):
                error(label + ': presenter must be video with audio')
            if track == 'overlays' and asset.get('type') not in ('image', 'video'):
                error(label + ': overlay must be image or video')
            source = item.get('sourceStartFrame', 0)
            if track == 'segments' and 'sourceStartFrame' not in item:
                error(label + ': sourceStartFrame required')
            if not integer(source):
                error(label + ': invalid sourceStartFrame')
            elif asset.get('type') in ('video', 'audio') and numeric(asset.get('durationSeconds')):
                if source + item['durationInFrames'] > asset['durationSeconds'] * fps + 1:
                    error(label + ': requested source range exceeds measured media duration')
            volume = item.get('volume', 1 if track == 'segments' else 0)
            if not numeric(volume) or not 0 <= volume <= 1:
                error(label + ': volume must be between 0 and 1')
            if track == 'overlays':
                if item.get('layout') not in ('full', 'pip', 'split'):
                    error(label + ': layout must be full/pip/split')
                if item.get('fit', 'contain') not in ('contain', 'cover'):
                    error(label + ': fit must be contain/cover')
                if item.get('transition', 'cut') not in ('cut', 'fade'):
                    error(label + ': transition must be cut/fade')
                if item.get('transition') == 'fade':
                    fade = item.get('fadeFrames', 6)
                    if not integer(fade, 1) or fade * 2 > item['durationInFrames']:
                        error(label + ': fadeFrames must be positive and fit both ends')
                rect = item.get('rect')
                if rect is not None:
                    if item.get('layout') != 'pip' or not isinstance(rect, dict):
                        error(label + ': rect is only supported for pip')
                    elif not all(numeric(rect.get(k)) for k in ('x', 'y', 'width', 'height')):
                        error(label + ': rect coordinates must be finite numbers')
                    elif (min(rect['x'], rect['y']) < 0 or min(rect['width'], rect['height']) <= 0
                          or rect['x'] + rect['width'] > t['width'] or rect['y'] + rect['height'] > t['height']):
                        error(label + ': rect is outside composition')
    for item in highlights:
        if not isinstance(item.get('text'), str) or not item['text'].strip():
            error('highlight requires nonempty text')
        elif len(item['text']) > 32:
            warnings.append('Long highlight: check visual bounds: ' + item['id'])
    for item in chapters:
        if not isinstance(item.get('title'), str) or not item['title'].strip():
            error('chapter requires nonempty title')
    captions = t.get('captions', [])
    cursor = 0
    if not isinstance(captions, list):
        error('captions must be a list')
        captions = []
    if not captions:
        warnings.append('No captions: confirm this is intended before delivering a captioned video')
    for i, caption in enumerate(captions):
        label = f'captions[{i}]'
        if not isinstance(caption, dict):
            error(label + ': must be an object')
            continue
        text = caption.get('text')
        if not isinstance(text, str) or not text.strip() or len(text.splitlines()) > 2:
            error(label + ': requires nonempty text with at most two explicit lines')
        elif len(text) > 48:
            warnings.append(label + ': long caption, check wrapping and reading speed')
        start, end = caption.get('startMs'), caption.get('endMs')
        if not numeric(start) or not numeric(end) or not 0 <= start < end <= milliseconds + 0.01:
            error(label + ': invalid final-timeline milliseconds')
        else:
            if start < cursor:
                error(label + ': overlaps previous caption or is unsorted')
            cursor = end
        for field in ('timestampMs', 'confidence'):
            value = caption.get(field)
            if field not in caption or (value is not None and not numeric(value)):
                error(label + ': ' + field + ' must be a number or null')
            elif field == 'confidence' and value is not None and not 0 <= value <= 1:
                error(label + ': confidence must be between 0 and 1')
    return errors, warnings


def srt_time(milliseconds):
    value = round(milliseconds)
    hours, value = divmod(value, 3600000)
    minutes, value = divmod(value, 60000)
    seconds, value = divmod(value, 1000)
    return f'{hours:02}:{minutes:02}:{seconds:02},{value:03}'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('timeline', type=Path)
    parser.add_argument('--public-dir', type=Path)
    parser.add_argument('--srt', type=Path)
    args = parser.parse_args()
    try:
        timeline = load_timeline(args.timeline)
        errors, warnings = validate(timeline, args.public_dir)
        if args.srt and args.srt.resolve() == args.timeline.resolve():
            errors.append('--srt must not overwrite timeline input')
        if args.srt and not errors:
            blocks = [f'{i}\n{srt_time(c["startMs"])} --> {srt_time(c["endMs"])}\n{c["text"].strip()}\n'
                      for i, c in enumerate(timeline.get('captions', []), 1)]
            args.srt.parent.mkdir(parents=True, exist_ok=True)
            args.srt.write_text('\n'.join(blocks), encoding='utf-8')
    except (OSError, ValueError, TypeError) as exc:
        errors, warnings = [str(exc)], []
    print(json.dumps({'valid': not errors, 'errors': errors, 'warnings': warnings}, ensure_ascii=False, indent=2))
    return 1 if errors else 0


if __name__ == '__main__':
    sys.exit(main())
