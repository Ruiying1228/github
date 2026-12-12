import type {Caption} from '@remotion/captions';

export type MediaAsset = {
  src: string;
  type: 'video' | 'image' | 'audio';
  durationSeconds?: number;
  hasAudio?: boolean;
  width?: number;
  height?: number;
};
export type Timed = {id: string; from: number; durationInFrames: number};
export type Segment = Timed & {assetId: string; sourceStartFrame: number; volume?: number};
export type Overlay = Timed & {
  assetId: string;
  sourceStartFrame?: number;
  layout: 'full' | 'pip' | 'split';
  fit?: 'contain' | 'cover';
  transition?: 'cut' | 'fade';
  fadeFrames?: number;
  volume?: number;
  rect?: {x: number; y: number; width: number; height: number};
};
export type Timeline = {
  version: 1;
  width: number;
  height: number;
  fps: number;
  durationInFrames: number;
  assets: Record<string, MediaAsset>;
  segments: Segment[];
  overlays: Overlay[];
  captions: Caption[];
  highlights: (Timed & {text: string})[];
  chapters: (Timed & {title: string; summary?: string})[];
  font?: {family: string; src?: string};
};
export type VideoProps = {timeline: Timeline};
