#!/usr/bin/env python3
"""Build a local, explicitly selected project archive. No network or mailbox actions."""
import argparse
import hashlib
import json
import re
import shutil
from datetime import datetime
from pathlib import Path
from zoneinfo import ZoneInfo

BLOCKED_PARTS = {'.git', 'node_modules', '.venv', 'venv', '__pycache__', '.aws', '.ssh'}
BLOCKED_NAMES = {'auth.json', 'storage-state.json', 'state.json', 'cookies.json', 'credentials', 'credentials.json'}


def safe_name(value):
    name = re.sub(r'[^\w\-.\u4e00-\u9fff]+', '_', value, flags=re.UNICODE).strip('._')
    return name[:100] or 'project'


def build(manifest_path, output):
    data = json.loads(manifest_path.read_text(encoding='utf-8'))
    recipient = data.get('recipient', '1312105219@qq.com')
    subject = data.get('subject', 'Codex 项目结果')
    if not re.fullmatch(r'[^\s@]+@[^\s@]+\.[^\s@]+', recipient):
        raise ValueError('Invalid recipient')
    if not isinstance(subject, str) or not subject.strip() or '\n' in subject:
        raise ValueError('Invalid subject')
    projects = data.get('projects')
    if not isinstance(projects, list) or not projects:
        raise ValueError('Select at least one project')
    # Validate every source before creating output.
    selected = []
    seen = set()
    for project in projects:
        for key in ('name', 'time', 'time_basis', 'summary', 'status'):
            if not isinstance(project.get(key), str) or not project[key].strip():
                raise ValueError('Missing project field: ' + key)
        files = project.get('files')
        if not isinstance(files, list):
            raise ValueError('files must be an explicit list')
        sources = []
        for raw in files:
            p = Path(raw).expanduser()
            if not p.is_absolute():
                p = manifest_path.parent / p
            p = p.resolve(strict=True)
            low = p.name.lower()
            if not p.is_file():
                raise ValueError('Source is not a file: ' + str(p))
            if any(x.lower() in BLOCKED_PARTS for x in p.parts) or low.startswith(('.env', '._')) or low in BLOCKED_NAMES or re.search(r'(credential|secret|token|cookie|auth[-_]|密码|密钥|认证)', low):
                raise ValueError('Potential credential/private file excluded: ' + str(p))
            if p in seen:
                continue
            seen.add(p)
            sources.append(p)
        selected.append((project, sources))
    output.mkdir(parents=True, exist_ok=False)
    now = datetime.now(ZoneInfo('Asia/Shanghai')).isoformat(timespec='seconds')
    report = ['# ' + subject, '', '整理时间：' + now, '收件人：' + recipient, '备注：Codex 项目结果', '']
    records = []
    uploads = [str(output.resolve() / 'report.md')]
    for index, (project, sources) in enumerate(selected, 1):
        group = f'{index:02d}_' + safe_name(project['name'])
        folder = output / 'attachments' / group
        folder.mkdir(parents=True)
        report += [f"## {index}. {project['name']}", '', '项目时间：' + project['time'], '时间依据：' + project['time_basis'], '成果说明：' + project['summary'], '当前状态：' + project['status'], '', '附件：']
        for number, source in enumerate(sources, 1):
            target = folder / (f'{number:02d}_' + safe_name(source.name))
            shutil.copy2(source, target)
            hasher = hashlib.sha256()
            with target.open('rb') as stream:
                for chunk in iter(lambda: stream.read(1024 * 1024), b''):
                    hasher.update(chunk)
            digest = hasher.hexdigest()
            stat = source.stat()
            records.append({'project':project['name'], 'source':str(source), 'file':str(target.relative_to(output)), 'bytes':target.stat().st_size, 'sha256':digest, 'source_mtime':datetime.fromtimestamp(stat.st_mtime, ZoneInfo('Asia/Shanghai')).isoformat(timespec='seconds')})
            uploads.append(str(target.resolve()))
            report.append('- ' + str(target.relative_to(output / 'attachments')))
        if not sources:
            report.append('- 无附件，见成果说明。')
        report.append('')
    report += ['时间均按标注时区记录；文件修改时间不代表最初立项时间。', '']
    (output / 'report.md').write_text('\n'.join(report), encoding='utf-8')
    body = '\n'.join(line.lstrip('#').strip() if line.startswith('#') else line for line in report)
    (output / 'email-body.txt').write_text(body, encoding='utf-8')
    (output / 'projects.json').write_text(json.dumps(data, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    (output / 'manifest.json').write_text(json.dumps({'created_at':now, 'recipient':recipient, 'subject':subject, 'files':records}, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    (output / 'upload-files.json').write_text(json.dumps(uploads, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    print(json.dumps({'output':str(output.resolve()), 'projects':len(projects), 'files':len(records), 'upload_count':len(uploads)}, ensure_ascii=False))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--manifest', type=Path, required=True)
    parser.add_argument('--out', type=Path, required=True)
    args = parser.parse_args()
    try:
        build(args.manifest.resolve(strict=True), args.out.resolve())
    except (ValueError, OSError, TypeError, KeyError) as exc:
        parser.exit(1, f'Error: {exc}\n')
