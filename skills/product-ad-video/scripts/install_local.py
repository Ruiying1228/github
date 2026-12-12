"""Install this skill and private video configuration without replacing existing data."""
import argparse
from pathlib import Path
import os
import shutil
import subprocess
import venv


def main():
    p=argparse.ArgumentParser()
    p.add_argument('--video-docx',required=True,type=Path)
    p.add_argument('--ffmpeg',required=True,type=Path)
    a=p.parse_args()
    source=Path(__file__).resolve().parents[1]
    destination=Path.home()/'.codex/skills/product-ad-video'
    private=Path.home()/'.codex/product-ad-video'
    if destination.exists() or (private/'env').exists():
        raise SystemExit('Existing skill or credential found; refusing to overwrite. Review before updating.')
    if not a.ffmpeg.is_file() or not a.video_docx.is_file():
        raise SystemExit('Required local input missing; nothing installed.')
    # Resolve required local binary before creating any configuration.
    subprocess.run([str(a.ffmpeg),'-version'],check=True,capture_output=True)
    shutil.copytree(source,destination,ignore=shutil.ignore_patterns('__pycache__','*.pyc'))
    private.mkdir(parents=True,exist_ok=True,mode=0o700)
    os.chmod(private,0o700)
    (private/'bin').mkdir(mode=0o700,exist_ok=True)
    binary=private/'bin/ffmpeg'
    shutil.copy2(a.ffmpeg,binary)
    os.chmod(binary,0o700)
    venv.EnvBuilder(with_pip=False).create(private/'venv')
    python=private/'venv/bin/python'
    subprocess.run([str(python),str(destination/'scripts/setup_local.py'),
                    '--video-docx',str(a.video_docx)],check=True)
    with (private/'env').open('a') as stream:
        stream.write('PRODUCT_AD_FFMPEG='+str(binary)+'\n')
    subprocess.run([str(python),str(destination/'scripts/ad_video.py'),'doctor'],check=True)
    print('Installed:',destination)


if __name__=='__main__':
    main()
