"""Offline contract, recovery, and real-media tests. Does not use real credentials."""
import importlib.util
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

spec=importlib.util.spec_from_file_location('ad_video',Path(__file__).with_name('ad_video.py'))
m=importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)


class WorkflowTests(unittest.TestCase):
    def test_duration_contract(self):
        for group in ('per-video','per-second'):
            for seconds in (.1,3,4,5,15,15.1,16,30,31.2,120):
                parts=m.split(seconds,30,group)
                self.assertEqual(sum(x['keep_frames'] for x in parts),round(seconds*30))
                self.assertTrue(all((5 if group=='per-video' else 4)<=x['generate_seconds']<=15 for x in parts))
                self.assertTrue(all(x['keep_frames']<=x['generate_seconds']*30 for x in parts))

    def test_parameter_groups(self):
        s={'prompt':'@图1 商品','generate_seconds':5,'frames':['a.png']}
        assets={'a.png':'https://example.test/a.png'}
        for group,field,ratio in [('per-video','reference_image_urls','aspect_ratio'),('per-second','referenceImages','ratio')]:
            p=m.payload({'group':group,'ratio':'9:16'},s,assets)
            self.assertEqual(p[field],[assets['a.png']])
            self.assertIn(ratio,p)
            self.assertEqual(p['model'],'minimax-h3')
        with self.assertRaises(ValueError): m.payload({'group':'per-video','ratio':'9:16'},s,{'a.png':'/local.png'})

    def make_job(self,root):
        p={'group':'per-video','target_seconds':1.2,'fps':30,'ratio':'16:9','width':320,'height':180,
           'segments':[{'id':'s01','generate_seconds':5,'keep_frames':18,'prompt':'@图1 商品','frames':['a.png']},
                       {'id':'s02','generate_seconds':5,'keep_frames':18,'prompt':'@图1 商品','frames':['b.png']}]}
        m.save(root/'plan.json',p)
        (root/'a.png').write_bytes(b'approved-a')
        (root/'b.png').write_bytes(b'approved-b')
        m.save(root/'assets.json',{'a.png':'https://example.test/a.png','b.png':'https://example.test/b.png'})
        state={'tasks':{},'plan_approval':{'sha256':m.digest(root/'plan.json')},
               'frame_approval':{'hashes':m.frame_hashes(root,p)}}
        m.save(root/'state.json',state)
        return p,state

    def test_confirmation_invalidates(self):
        with tempfile.TemporaryDirectory() as temp:
            root=Path(temp); p,state=self.make_job(root)
            m.approved(root,p,state)
            (root/'a.png').write_bytes(b'changed')
            with self.assertRaises(ValueError):m.approved(root,p,state)
            state.pop('plan_approval')
            with self.assertRaises(ValueError):m.approved(root,p,state,frames=False)

    def test_post_timeout_blocks_duplicate(self):
        with tempfile.TemporaryDirectory() as temp:
            root=Path(temp); self.make_job(root)
            argv=['ad_video.py','submit','--job',str(root),'--segment','s01']
            with patch.object(m.sys,'argv',argv),patch.object(m,'credentials',return_value=('https://example.test','mock-only','fingerprint')),patch.object(m,'check_assets'),patch.object(m,'fetch',side_effect=TimeoutError) as post:
                with self.assertRaises(TimeoutError):m.main()
                self.assertEqual(m.read(root/'state.json')['tasks']['s01']['status'],'submission_unknown')
                with self.assertRaises(ValueError):m.main()
                self.assertEqual(post.call_count,1)

    def test_remote_identity(self):
        with tempfile.TemporaryDirectory() as temp:
            root=Path(temp);p,_=self.make_job(root)
            with patch.object(m,'fetch',return_value=io.BytesIO(b'wrong image')):
                with self.assertRaises(ValueError):m.check_assets(root,p,m.read(root/'assets.json'))

    def test_image_preflight_no_post(self):
        img_spec=importlib.util.spec_from_file_location('image_runner',Path(__file__).with_name('image_runner.py'))
        image=importlib.util.module_from_spec(img_spec);img_spec.loader.exec_module(image)
        with tempfile.TemporaryDirectory() as temp:
            root=Path(temp);self.make_job(root)
            with patch.dict('sys.modules',{'ad_video':m}):
                for suffix in ('','.submission.json','.response.json'):
                    output=root/'new.png'
                    marker=Path(str(output)+suffix)
                    marker.write_text('{}')
                    with patch.object(m.sys,'argv',['image_runner.py','edit','--job',str(root),'--out',str(output)]):
                        with self.assertRaises(SystemExit):image.main()
                    marker.unlink()

    def test_real_render_mixed_audio(self):
        with tempfile.TemporaryDirectory() as temp:
            root=Path(temp);p,_=self.make_job(root)
            (root/'clips').mkdir()
            exe=m.ffmpeg()
            m.run([exe,'-y','-v','error','-f','lavfi','-i','color=c=red:s=320x180:r=24:d=1',
                   '-c:v','libx264','-pix_fmt','yuv420p',root/'clips/s01.mp4'])
            m.run([exe,'-y','-v','error','-f','lavfi','-i','color=c=blue:s=240x240:r=25:d=1',
                   '-f','lavfi','-i','sine=frequency=440:duration=1','-c:v','libx264',
                   '-pix_fmt','yuv420p','-c:a','aac',root/'clips/s02.mp4'])
            info=m.render(root,p)
            self.assertAlmostEqual(info['duration'],1.2,delta=.1)
            self.assertEqual((info['width'],info['height']),(320,180))
            self.assertTrue(info['audio'])
            self.assertTrue((root/'final.mp4').stat().st_size>1000)
            # Verify both shots survive, rather than a frozen first shot.
            for t,channel in [('0.2',0),('0.9',2)]:
                raw=__import__('subprocess').run([exe,'-v','error','-ss',t,'-i',str(root/'final.mp4'),
                       '-frames:v','1','-vf','scale=1:1','-f','rawvideo','-pix_fmt','rgb24','-'],capture_output=True,check=True).stdout
                self.assertGreater(raw[channel],180)
            short=root/'short.wav'
            m.run([exe,'-y','-v','error','-f','lavfi','-i','sine=duration=0.2',short])
            with self.assertRaises(ValueError):m.render(root,p,short)


if __name__=='__main__':
    unittest.main(verbosity=2)
