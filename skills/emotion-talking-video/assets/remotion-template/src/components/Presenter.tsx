import {Video} from '@remotion/media';
import {AbsoluteFill, Sequence, staticFile, useCurrentFrame, useVideoConfig} from 'remotion';
import type {Timeline} from '../types';

// Keep every presenter Sequence mounted across overlay/layout changes so its audio stays continuous.
export const Presenter = ({timeline}: {timeline: Timeline}) => {
  const frame = useCurrentFrame();
  const {fps} = useVideoConfig();
  const split = timeline.overlays.some(o => o.layout === 'split' && frame >= o.from && frame < o.from + o.durationInFrames);
  return <AbsoluteFill>
    {timeline.segments.map(segment => <Sequence key={segment.id} from={segment.from}
      durationInFrames={segment.durationInFrames} premountFor={Math.round(fps / 2)}>
      <div style={{position: 'absolute', inset: 0, right: split ? '50%' : 0}}>
        <Video src={staticFile(timeline.assets[segment.assetId].src)}
          trimBefore={segment.sourceStartFrame} volume={segment.volume ?? 1} objectFit="contain"
          style={{width: '100%', height: '100%'}} />
      </div>
    </Sequence>)}
  </AbsoluteFill>;
};
