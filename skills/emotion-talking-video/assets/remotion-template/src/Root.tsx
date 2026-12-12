import {Composition} from 'remotion';
import {TalkingVideo} from './TalkingVideo';
import type {VideoProps} from './types';

const defaults: VideoProps = {timeline: {
  version: 1, width: 1920, height: 1080, fps: 30, durationInFrames: 90,
  assets: {}, segments: [], overlays: [], captions: [], highlights: [], chapters: [],
}};

export const RemotionRoot = () => <Composition
  id="TalkingVideo"
  component={TalkingVideo}
  width={1920}
  height={1080}
  fps={30}
  durationInFrames={90}
  defaultProps={defaults}
  calculateMetadata={({props}) => ({
    width: props.timeline.width, height: props.timeline.height,
    fps: props.timeline.fps, durationInFrames: props.timeline.durationInFrames,
  })}
/>;
