import {Video} from '@remotion/media';
import {Img, interpolate, staticFile, useCurrentFrame, useVideoConfig} from 'remotion';
import type {MediaAsset, Overlay} from '../types';

export const SupportingMedia = ({overlay: o, asset}: {overlay: Overlay; asset: MediaAsset}) => {
  const frame = useCurrentFrame();
  const {width, height} = useVideoConfig();
  const fade = o.fadeFrames ?? 6;
  const opacity = o.transition === 'fade' ? interpolate(frame,
    [0, fade, o.durationInFrames - fade, o.durationInFrames], [0, 1, 1, 0],
    {extrapolateLeft: 'clamp', extrapolateRight: 'clamp'}) : 1;
  const box = o.layout === 'full' ? {left: 0, top: 0, width, height}
    : o.layout === 'split' ? {left: width / 2, top: 0, width: width / 2, height}
    : {left: o.rect?.x ?? width * 0.62, top: o.rect?.y ?? height * 0.08,
        width: o.rect?.width ?? width * 0.34, height: o.rect?.height ?? height * 0.34};
  const style = {width: '100%', height: '100%', objectFit: o.fit ?? 'contain'} as const;
  return <div style={{position: 'absolute', ...box, opacity, backgroundColor: '#111827',
    overflow: 'hidden', borderRadius: o.layout === 'pip' ? 12 : 0}}>
    {asset.type === 'image' ? <Img src={staticFile(asset.src)} style={style} />
      : <Video src={staticFile(asset.src)} trimBefore={o.sourceStartFrame ?? 0}
          muted={(o.volume ?? 0) === 0} volume={o.volume ?? 0} objectFit={o.fit ?? 'contain'}
          style={{width: '100%', height: '100%'}} />}
  </div>;
};
