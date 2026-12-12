#!/usr/bin/env python3
"""Read media metadata without changing source files (Python standard library)."""
import argparse
import hashlib
import json
import math
import re
import shlex
import subprocess
import sys
from pathlib import Path

IMAGES = {'.png', '.jpg', '.jpeg', '.webp', '.bmp', '.tif', '.tiff', '.avif', '.heic'}
VIDEOS = {'.mp4', '.mov', '.m4v', '.webm', '.mkv', '.avi', '.mts', '.m2ts', '.gif'}
AUDIOS = {'.wav', '.mp3', '.m4a', '.aac', '.flac', '.ogg', '.aiff', '.aif'}


def number(value, fallback=None):
    try:
        n = float(value)
        return n if math.isfinite(n) else fallback
    except (TypeError, ValueError):
        return fallback


def rate(value):
    try:
        a, b = str(value).split('/')
        return number(a) / number(b) if number(b) else None
    except (ValueError, TypeError):
        return number(value)


def run_command(command, args, timeout=120):
    prefix = shlex.split(command)
    if not prefix:
        raise ValueError('Empty media command')
    try:
        result = subprocess.run(prefix + [str(a) for a in args], capture_output=True,
                                text=True, encoding='utf-8', errors='replace', timeout=timeout)
    except FileNotFoundError as exc:
        raise RuntimeError('Media command not found; use --ffprobe-cmd / --ffmpeg-cmd') from exc
    if result.returncode:
        raise RuntimeError(result.stderr[-3000:] or result.stdout[-3000:] or 'Media command failed')
    return result


def probe(path, command='ffprobe'):
    result = run_command(command, ['-v', 'error', '-show_format', '-show_streams', '-of', 'json', str(Path(path).resolve())])
    raw = result.stdout.strip()
    try:
        return json.loads(raw)
    except json.JSONDecodeError:
        # A package-manager wrapper can print a status line before FFprobe JSON.
        start = raw.find('{')
        if start < 0:
            raise ValueError('FFprobe returned no JSON')
        return json.loads(raw[start:])


def describe(path, command='ffprobe', public_dir=None):
    path = Path(path).resolve()
    data = probe(path, command)
    streams = data.get('streams', [])
    video = next((s for s in streams if s.get('codec_type') == 'video'
                  and not s.get('disposition', {}).get('attached_pic')), None)
    audio = next((s for s in streams if s.get('codec_type') == 'audio'), None)
    kind = 'image' if path.suffix.lower() in IMAGES else 'video' if video else 'audio' if audio else None
    if not kind:
        raise ValueError('No supported media stream found')
    rotation = number((video or {}).get('tags', {}).get('rotate'), 0)
    for side in (video or {}).get('side_data_list', []):
        if 'rotation' in side:
            rotation = number(side['rotation'], 0)
    width, height = (video or {}).get('width'), (video or {}).get('height')
    if width and height and abs(round(rotation)) % 180 == 90:
        width, height = height, width
    duration = number((video or audio or {}).get('duration'))
    duration = duration if duration is not None else number(data.get('format', {}).get('duration'))
    src = None
    if public_dir:
        try:
            src = path.relative_to(Path(public_dir).resolve()).as_posix()
        except ValueError:
            pass
    stem = re.sub(r'[^a-zA-Z0-9_-]+', '-', path.stem).strip('-') or 'media'
    return {
        'id': stem + '-' + hashlib.sha256(str(path).encode()).hexdigest()[:8],
        'originalPath': str(path), 'src': src, 'needsStaging': src is None,
        'type': kind, 'durationSeconds': None if kind == 'image' else duration,
        'width': width, 'height': height, 'hasAudio': audio is not None,
        'fps': rate((video or {}).get('avg_frame_rate')) if kind == 'video' else None,
        'rotation': rotation, 'sizeBytes': path.stat().st_size,
        'videoCodec': (video or {}).get('codec_name'), 'audioCodec': (audio or {}).get('codec_name'),
        'probe': data,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('inputs', nargs='+', type=Path)
    parser.add_argument('--public-dir', type=Path)
    parser.add_argument('--ffprobe-cmd', default='ffprobe')
    parser.add_argument('--out', type=Path)
    args = parser.parse_args()
    files, errors = set(), []
    for source in args.inputs:
        if source.is_dir():
            files.update(p.resolve() for p in source.rglob('*') if p.is_file()
                         and p.suffix.lower() in IMAGES | VIDEOS | AUDIOS)
        elif source.is_file():
            files.add(source.resolve())
        else:
            errors.append({'path': str(source), 'error': 'Input does not exist'})
    if not files and not errors:
        errors.append({'error': 'No media files found'})
    if args.out and args.out.resolve() in files:
        parser.error('--out must not overwrite an input file')
    assets = []
    for path in sorted(files):
        try:
            assets.append(describe(path, args.ffprobe_cmd, args.public_dir))
        except (RuntimeError, ValueError, OSError, subprocess.TimeoutExpired) as exc:
            errors.append({'path': str(path), 'error': str(exc)})
    report = {'schemaVersion': 1, 'assets': assets, 'errors': errors,
              'contentReview': 'pending: inspect visual content and listen to relevant audio'}
    output = json.dumps(report, ensure_ascii=False, indent=2) + '\n'
    if args.out:
        args.out.parent.mkdir(parents=True, exist_ok=True)
        args.out.write_text(output, encoding='utf-8')
        print(json.dumps({'assets': len(assets), 'errors': errors, 'report': str(args.out)}, ensure_ascii=False))
    else:
        print(output, end='')
    return 1 if errors else 0


if __name__ == '__main__':
    sys.exit(main())
