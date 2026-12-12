"""Extract only the video key into a private external dotenv file."""
import argparse
import os
from pathlib import Path
import re
from zipfile import ZipFile
import xml.etree.ElementTree as ET


def main():
    p = argparse.ArgumentParser()
    p.add_argument('--video-docx', required=True, type=Path)
    p.add_argument('--group', choices=['per-video', 'per-second'], default='')
    a = p.parse_args()
    with ZipFile(a.video_docx) as z:
        el = ET.fromstring(z.read('word/document.xml'))
        raw = '\n'.join(n.text or '' for n in el.iter('{http://schemas.openxmlformats.org/wordprocessingml/2006/main}t'))
    keys = set(re.findall(r'sk-[A-Za-z0-9_-]+', raw))
    if len(keys) != 1 or 'https://api-hk.aihge.com' not in raw:
        raise SystemExit('Expected one video key and the configured endpoint; nothing written.')
    folder = Path.home() / '.codex/product-ad-video'
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    os.chmod(folder, 0o700)
    dest = folder / 'env'
    fd = os.open(dest, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, 'w') as f:
        f.write('PRODUCT_AD_VIDEO_BASE_URL=https://api-hk.aihge.com\n')
        f.write('PRODUCT_AD_VIDEO_API_KEY=' + keys.pop() + '\n')
        f.write('PRODUCT_AD_VIDEO_GROUP=' + a.group + '\n')
    print('Video credential configured privately; global image credential preserved. Group:', a.group or 'not yet confirmed')


if __name__ == '__main__':
    main()
