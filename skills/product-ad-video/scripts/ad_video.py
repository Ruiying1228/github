"""Approval-bound H3 jobs and deterministic local MP4 assembly. No POST retries."""
import argparse
import contextlib
import fcntl
import hashlib
import json
import math
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

RATIOS = {'21:9', '16:9', '4:3', '1:1', '3:4', '9:16'}


def digest(p):
    return hashlib.sha256(Path(p).read_bytes()).hexdigest()


def save(p, value):
    p = Path(p)
    p.parent.mkdir(parents=True, exist_ok=True)
    tmp = p.with_name(p.name + '.tmp')
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    os.chmod(tmp, 0o600)
    with os.fdopen(fd, 'w') as f:
        json.dump(value, f, ensure_ascii=False, indent=2)
    tmp.replace(p)


def read(p):
    return json.loads(Path(p).read_text())


def config():
    result = dict(os.environ)
    p = Path.home() / '.codex/product-ad-video/env'
    if p.exists():
        if p.stat().st_mode & 0o077:
            raise ValueError('Video env must have permissions 0600.')
        for line in p.read_text().splitlines():
            if line.strip() and not line.lstrip().startswith('#'):
                k, v = line.split('=', 1)
                if k.startswith('PRODUCT_AD_'):
                    result[k] = v.strip().strip('\"\'')
    return result


def ffmpeg():
    c = config()
    exe = c.get('PRODUCT_AD_FFMPEG') or shutil.which('ffmpeg')
    if not exe:
        import imageio_ffmpeg
        exe = imageio_ffmpeg.get_ffmpeg_exe()
    return exe


def run(args):
    p = subprocess.run([str(x) for x in args], capture_output=True, text=True)
    if p.returncode:
        raise ValueError('Media operation failed: ' + p.stderr[-1600:])
    return p


def probe(p):
    # FFmpeg's input report works even when ffprobe is not installed.
    r = subprocess.run([ffmpeg(), '-hide_banner', '-i', str(p)], capture_output=True, text=True)
    s = r.stderr
    d = re.search(r'Duration: (\d+):(\d+):(\d+(?:\.\d+)?)', s)
    v = re.search(r'Video:.*?\b(\d{2,5})x(\d{2,5})\b', s)
    if not d:
        raise ValueError('Cannot read media duration.')
    return {'duration': int(d[1])*3600 + int(d[2])*60 + float(d[3]),
            'width': int(v[1]) if v else None, 'height': int(v[2]) if v else None,
            'audio': 'Audio:' in s}


def split(seconds, fps, group):
    if not math.isfinite(seconds) or seconds <= 0 or not 1 <= fps <= 120:
        raise ValueError('Positive duration and fps 1–120 required.')
    total = round(seconds * fps)
    if total < 1:
        raise ValueError('Duration must cover at least one frame.')
    count = math.ceil(total / (15 * fps))
    q, remainder = divmod(total, count)
    minimum = 5 if group == 'per-video' else 4
    return [{'id': f's{i+1:02}', 'keep_frames': q + (i < remainder),
             'generate_seconds': max(minimum, math.ceil((q + (i < remainder))/fps))}
            for i in range(count)]


def plan(job):
    p = read(job / 'plan.json')
    if p.get('group') not in ('per-video', 'per-second') or p.get('ratio') not in RATIOS:
        raise ValueError('Confirm group and supported ratio first.')
    fps = p['fps']
    if type(fps) is not int or not 1 <= fps <= 120:
        raise ValueError('Integer fps 1–120 required.')
    target = p['target_seconds']
    if not isinstance(target, (int, float)) or not math.isfinite(target) or target <= 0:
        raise ValueError('Positive finite target_seconds required.')
    w, h = p['width'], p['height']
    rw, rh = map(int, p['ratio'].split(':'))
    if any(type(x) is not int or x < 16 or x % 2 for x in (w,h)) or abs(w/h-rw/rh) > .01:
        raise ValueError('Even output dimensions must match the planned ratio.')
    ids = set()
    for s in p['segments']:
        sid = s['id']
        if not re.fullmatch(r'[a-zA-Z0-9_-]+', sid) or sid in ids:
            raise ValueError('Unique safe segment IDs required.')
        ids.add(sid)
        d, frames = s['generate_seconds'], s['keep_frames']
        if type(d) is not int or not (5 if p['group']=='per-video' else 4) <= d <= 15:
            raise ValueError('Unsupported generation duration.')
        if type(frames) is not int or not 1 <= frames <= d*fps or not s['prompt'].strip():
            raise ValueError('Segment frames exceed generated duration or prompt is empty.')
        if not 1 <= len(s['frames']) <= 9:
            raise ValueError('Every segment needs 1–9 approved reference images.')
        for frame in s['frames']:
            rel = Path(frame)
            if rel.is_absolute() or '..' in rel.parts:
                raise ValueError('Frame paths must be inside the job directory.')
    if sum(s['keep_frames'] for s in p['segments']) != round(target*fps):
        raise ValueError('Segment frame counts must match target duration.')
    if p.get('resolution', '768p') not in ('768p', '2k'):
        raise ValueError('Unsupported resolution.')
    return p


def frame_hashes(job, p):
    return {x: digest(job/x) for s in p['segments'] for x in s['frames']}


def approved(job, p, state, frames=True):
    if state.get('plan_approval', {}).get('sha256') != digest(job/'plan.json'):
        raise ValueError('Current plan has no recorded user approval.')
    if frames and state.get('frame_approval', {}).get('hashes') != frame_hashes(job, p):
        raise ValueError('Current reference frames have no recorded user approval.')


class SafeRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        if urllib.parse.urlparse(newurl).scheme != 'https':
            raise ValueError('Refusing non-HTTPS redirect.')
        redirected = super().redirect_request(req, fp, code, msg, headers, newurl)
        if urllib.parse.urlparse(req.full_url).netloc != urllib.parse.urlparse(newurl).netloc:
            redirected.remove_header('Authorization')
        return redirected


def fetch(url, key=None, payload=None):
    if urllib.parse.urlparse(url).scheme != 'https':
        raise ValueError('HTTPS required.')
    headers = {'Authorization': 'Bearer '+key} if key else {}
    data = None
    if payload is not None:
        data = json.dumps(payload).encode()
        headers['Content-Type'] = 'application/json'
    request = urllib.request.Request(url, data=data, headers=headers)
    try:
        return urllib.request.build_opener(SafeRedirect()).open(request, timeout=60)
    except urllib.error.HTTPError as exc:
        # Do not print private server response or request URL.
        raise ValueError(f'API HTTP {exc.code}; retain original task state.') from None


def credentials(p, state=None):
    c = config()
    key = c.get('PRODUCT_AD_VIDEO_API_KEY')
    base = c.get('PRODUCT_AD_VIDEO_BASE_URL', '').rstrip('/').removesuffix('/v1')
    if not key or base != 'https://api-hk.aihge.com':
        raise ValueError('Configure the documented video endpoint and key.')
    if c.get('PRODUCT_AD_VIDEO_GROUP') and c['PRODUCT_AD_VIDEO_GROUP'] != p['group']:
        raise ValueError('Plan group differs from configured account group.')
    fingerprint = hashlib.sha256(key.encode()).hexdigest()
    if state and state.get('key_fingerprint') not in (None, fingerprint):
        raise ValueError('Use the original key for existing video jobs.')
    return base, key, fingerprint


def payload(p, segment, assets):
    field = 'reference_image_urls' if p['group']=='per-video' else 'referenceImages'
    ratio = 'aspect_ratio' if p['group']=='per-video' else 'ratio'
    urls = [assets[x] for x in segment['frames']]
    if any(urllib.parse.urlparse(x).scheme != 'https' for x in urls):
        raise ValueError('Reference URLs must be public HTTPS.')
    return {'model':'minimax-h3', 'prompt':segment['prompt'], 'duration':segment['generate_seconds'],
            'resolution':p.get('resolution','768p'), ratio:p['ratio'], field:urls}


def check_assets(job, p, assets):
    for path, expected in frame_hashes(job,p).items():
        with fetch(assets[path]) as response:
            data = response.read(20*1024**2 + 1)
        if len(data)>20*1024**2 or hashlib.sha256(data).hexdigest()!=expected:
            raise ValueError('Remote reference differs from approved file: '+path)


@contextlib.contextmanager
def locked(job):
    job.mkdir(parents=True, exist_ok=True)
    fd = os.open(job/'.lock', os.O_RDWR|os.O_CREAT, 0o600)
    with os.fdopen(fd, 'w') as stream:
        fcntl.flock(stream, fcntl.LOCK_EX | fcntl.LOCK_NB)
        yield


def render(job, p, audio=None):
    exe = ffmpeg()
    if audio and probe(audio)['duration'] + .02 < p['target_seconds']:
        raise ValueError('External audio is shorter than the target; do not loop automatically.')
    normal = job/'rendered'
    normal.mkdir(exist_ok=True)
    reports = []
    for s in p['segments']:
        source = job/'clips'/f"{s['id']}.mp4"
        info = probe(source)
        seconds = s['keep_frames']/p['fps']
        if info['duration'] + .5/p['fps'] < seconds:
            raise ValueError('Source clip shorter than planned segment: '+s['id'])
        args = [exe, '-y', '-v', 'error', '-i', source]
        if not info['audio']:
            args += ['-f','lavfi','-i','anullsrc=r=48000:cl=stereo']
        vf = f"scale={p['width']}:{p['height']}:force_original_aspect_ratio=decrease,pad={p['width']}:{p['height']}:(ow-iw)/2:(oh-ih)/2,fps={p['fps']},setsar=1"
        args += ['-map','0:v:0','-map','0:a:0' if info['audio'] else '1:a:0',
                 '-vf',vf,'-frames:v',s['keep_frames'],'-t',seconds,
                 '-c:v','libx264','-preset','fast','-crf','18','-pix_fmt','yuv420p',
                 '-af','apad','-c:a','aac','-ar','48000','-ac','2', normal/f"{s['id']}.mp4"]
        run(args)
        reports.append({'segment':s['id'], 'source':info})
    listing = normal/'concat.txt'
    listing.write_text(''.join(f"file '{s['id']}.mp4'\n" for s in p['segments']))
    args = [exe,'-y','-v','error','-f','concat','-safe','1','-i',listing]
    if audio:
        args += ['-i',Path(audio).resolve(),'-map','0:v:0','-map','1:a:0']
    else:
        args += ['-map','0:v:0','-map','0:a:0']
    out = job/'final.part.mp4'
    args += ['-frames:v',sum(s['keep_frames'] for s in p['segments']),'-t',p['target_seconds'],
             '-c:v','libx264','-preset','fast','-crf','18','-pix_fmt','yuv420p',
             '-c:a','aac','-ar','48000','-ac','2','-movflags','+faststart',out]
    run(args)
    run([exe,'-v','error','-xerror','-i',out,'-f','null','-'])
    info = probe(out)
    if (info['width'],info['height']) != (p['width'],p['height']) or abs(info['duration']-round(p['target_seconds']*p['fps'])/p['fps']) > max(.1,1/p['fps']):
        raise ValueError('Final dimensions or duration do not match plan.')
    out.replace(job/'final.mp4')
    save(job/'delivery-check.json', {'mechanical_checks':'passed','final':info,'segments':reports,
                                    'visual_audio_review':'requires agent review'})
    return info


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='command',required=True)
    sub.add_parser('doctor')
    sp = sub.add_parser('split')
    sp.add_argument('--seconds',type=float,required=True)
    sp.add_argument('--fps',type=int,default=30)
    sp.add_argument('--group',choices=['per-video','per-second'],required=True)
    for name in ['approve-plan','approve-frames','check-assets','submit','status','download','render','adopt-task']:
        sp = sub.add_parser(name)
        sp.add_argument('--job',type=Path,required=True)
        if name.startswith('approve') or name=='adopt-task':
            sp.add_argument('--note',required=True)
        if name in ('submit','status','download','adopt-task'):
            sp.add_argument('--segment',required=True)
        if name=='adopt-task':
            sp.add_argument('--task-id',required=True)
        if name=='submit':
            sp.add_argument('--dry-run',action='store_true')
        if name=='render':
            sp.add_argument('--audio',type=Path)
    a = parser.parse_args()
    if a.command=='doctor':
        c=config()
        try: media=bool(Path(ffmpeg()).exists())
        except (ImportError,RuntimeError): media=False
        print(json.dumps({'video_key_configured':bool(c.get('PRODUCT_AD_VIDEO_API_KEY')),
                          'video_group':c.get('PRODUCT_AD_VIDEO_GROUP') or 'requires confirmation',
                          'global_image_env':(Path.home()/'.codex/imagegen/env').exists(),
                          'ffmpeg_ready':media},ensure_ascii=False)); return
    if a.command=='split':
        print(json.dumps(split(a.seconds,a.fps,a.group),indent=2)); return
    job=a.job.resolve()
    with locked(job):
        p=plan(job)
        state=read(job/'state.json') if (job/'state.json').exists() else {'tasks':{}}
        if a.command=='approve-plan':
            if state.get('tasks'):
                raise ValueError('Use a new job directory when revising a submitted production.')
            state['plan_approval']={'sha256':digest(job/'plan.json'),'note':a.note,'time':time.time()}
            state.pop('frame_approval',None)
        elif a.command=='approve-frames':
            approved(job,p,state,frames=False)
            if state.get('tasks'):
                raise ValueError('Use a new job directory when changing submitted frames.')
            state['frame_approval']={'hashes':frame_hashes(job,p),'note':a.note,'time':time.time()}
        else:
            approved(job,p,state)
            if a.command=='render':
                print(json.dumps(render(job,p,a.audio),ensure_ascii=False));return
            if a.command=='check-assets':
                check_assets(job,p,read(job/'assets.json')); print('Approved reference URLs verified.');return
            segment=next(s for s in p['segments'] if s['id']==a.segment)
            task=state['tasks'].get(a.segment)
            if a.command=='submit':
                request=payload(p,segment,read(job/'assets.json'))
                if a.dry_run:
                    print(json.dumps({**request, next(k for k in request if k.startswith('reference')):['[private approved URL]']},ensure_ascii=False));return
                if task:
                    raise ValueError('Submission already recorded; recover original task, never resubmit automatically.')
                base,key,fingerprint=credentials(p,state)
                check_assets(job,p,{x:read(job/'assets.json')[x] for x in frame_hashes(job,p)})
                state['key_fingerprint']=fingerprint
                task={'status':'submission_unknown','submitted_at':time.time(),'group':p['group']}
                state['tasks'][a.segment]=task
                save(job/'state.json',state)
                with fetch(base+'/v1/videos',key,request) as response:
                    result=json.load(response)
                tid=result.get('id') or result.get('task_id')
                if not tid or not re.fullmatch(r'[A-Za-z0-9_-]+',str(tid)):
                    raise ValueError('No safe task ID returned; submission remains unknown.')
                task.update(id=tid,status=result.get('status','queued'))
            elif a.command=='adopt-task':
                if not task or task.get('id') or task.get('status')!='submission_unknown':
                    raise ValueError('Only recover an existing unknown submission with a verified original task ID.')
                if not re.fullmatch(r'[A-Za-z0-9_-]+',a.task_id):
                    raise ValueError('Invalid task ID.')
                credentials(p,state)
                task.update(id=a.task_id,status='queued',recovery_note=a.note)
            else:
                if not task or not task.get('id'):
                    raise ValueError('No known original task ID; recover it before querying or downloading.')
                base,key,_=credentials(p,state)
                url=base+'/v1/videos/'+task['id']
                if a.command=='status':
                    with fetch(url,key) as response: result=json.load(response)
                    status=result.get('status','unknown')
                    task['status']=status
                    task['last_checked_at']=time.time()
                    task['unknown_count']=0 if status in ('queued','pending','processing','in_progress','completed','failed','manual_review') else task.get('unknown_count',0)+1
                    task['stop_polling']=status in ('failed','manual_review') or task['unknown_count']>=3 or time.time()-task['submitted_at']>1800
                    error=result.get('error')
                    task['error_code']=error.get('code') if isinstance(error,dict) else None
                elif a.command=='download':
                    if task['status']!='completed':
                        raise ValueError('Query original task until completed before downloading.')
                    dest=job/'clips'/f'{a.segment}.mp4'
                    dest.parent.mkdir(exist_ok=True)
                    part=dest.with_suffix('.mp4.part')
                    with fetch(url+'/content',key) as response,part.open('wb') as f:
                        mime=response.headers.get('Content-Type','').split(';')[0]
                        if not (mime.startswith('video/') or mime=='application/octet-stream'):
                            raise ValueError('Download did not return video content.')
                        shutil.copyfileobj(response,f)
                    with part.open('rb') as f: header=f.read(12)
                    if header[4:8]!=b'ftyp':
                        raise ValueError('Download is not MP4; retain task and retry GET only.')
                    probe(part)
                    run([ffmpeg(),'-v','error','-xerror','-i',part,'-f','null','-'])
                    part.replace(dest)
                    task['downloaded']=True
        save(job/'state.json',state)
        print(json.dumps({'ok':True,'command':a.command,'task':state.get('tasks',{}).get(getattr(a,'segment',''))},ensure_ascii=False))


if __name__=='__main__':
    try:
        main()
    except Exception as exc:
        if isinstance(exc,(ValueError,FileNotFoundError,BlockingIOError)):
            print(str(exc),file=sys.stderr)
        else:
            print(f'Operation stopped ({type(exc).__name__}); inspect local state and do not repeat POST.',file=sys.stderr)
        raise SystemExit(1)
