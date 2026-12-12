import {loadFont} from '@remotion/fonts';
import {useEffect, useState} from 'react';
import {AbsoluteFill, Sequence, cancelRender, continueRender, delayRender, staticFile, useVideoConfig} from 'remotion';
import {Presenter} from './components/Presenter';
import {SupportingMedia} from './components/SupportingMedia';
import {Captions} from './components/Captions';
import type {VideoProps} from './types';

export const TalkingVideo = ({timeline}: VideoProps) => {
  const {fps} = useVideoConfig();
  const [handle] = useState(() => delayRender('Wait for subtitle font'));
  useEffect(() => {
    let cancelled = false;
    const ready = async () => {
      if (timeline.font?.src) await loadFont({family: timeline.font.family, url: staticFile(timeline.font.src)});
      await document.fonts.ready;
      if (!cancelled) continueRender(handle);
    };
    ready().catch(cancelRender);
    return () => {cancelled = true;};
  }, [handle, timeline.font?.family, timeline.font?.src]);
  if (!timeline.segments.length) throw new Error('Provide a validated timeline.json with presenter segments via --props');
  return <AbsoluteFill style={{backgroundColor: '#111827',
    fontFamily: timeline.font?.family ?? '"PingFang SC", "Hiragino Sans GB", "Microsoft YaHei", "Noto Sans CJK SC", sans-serif'}}>
    <Presenter timeline={timeline} />
    {timeline.overlays.map(o => <Sequence key={o.id} from={o.from} durationInFrames={o.durationInFrames}
      premountFor={Math.round(fps / 2)}>
      <SupportingMedia overlay={o} asset={timeline.assets[o.assetId]} />
    </Sequence>)}
    <Captions timeline={timeline} />
  </AbsoluteFill>;
};
