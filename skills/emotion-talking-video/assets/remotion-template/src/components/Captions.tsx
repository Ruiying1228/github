import {useCurrentFrame, useVideoConfig} from 'remotion';
import type {Timeline} from '../types';

export const Captions = ({timeline}: {timeline: Timeline}) => {
  const frame = useCurrentFrame();
  const {fps, height} = useVideoConfig();
  const ms = frame / fps * 1000;
  const active = timeline.captions.find(c => ms >= c.startMs && ms < c.endMs);
  const highlight = timeline.highlights.find(h => frame >= h.from && frame < h.from + h.durationInFrames);
  const scale = height / 1080;
  return <>
    {highlight && <div style={{position: 'absolute', top: '6%', left: '6%', maxWidth: '88%',
      color: '#fff', background: 'rgba(17,24,39,0.88)', borderLeft: `${5 * scale}px solid #60a5fa`,
      padding: `${12 * scale}px ${24 * scale}px`, fontSize: 42 * scale, fontWeight: 600,
      whiteSpace: 'pre-wrap', overflowWrap: 'anywhere'}}>{highlight.text}</div>}
    {active && <div style={{position: 'absolute', bottom: '6.5%', left: '8%', width: '84%',
      textAlign: 'center', color: '#fff', fontSize: 44 * scale, lineHeight: 1.4, fontWeight: 500}}>
      <span style={{display: 'inline-block', background: 'rgba(0,0,0,0.73)',
        padding: `${8 * scale}px ${22 * scale}px`, borderRadius: 8 * scale,
        whiteSpace: 'pre-wrap', overflowWrap: 'anywhere'}}>{active.text}</span>
    </div>}
  </>;
};
