# 时间线数据约定

渲染属性文件使用 `{ "timeline": { ... } }`；三个 Python 脚本同时接受这一包装形式或裸 timeline 对象。Remotion CLI 使用包装形式。全部素材引用为项目 `public/` 内的相对路径，不使用绝对路径、远程 URL 或 `..`。

## 核心字段

| 字段 | 含义 |
| --- | --- |
| `version` | 当前为 `1` |
| `width`, `height`, `fps` | 默认 1920、1080、30，宽高须为正偶数 |
| `durationInFrames` | 成片总帧数，正整数 |
| `assets` | 素材 ID 到媒体对象的映射 |
| `segments` | 连续覆盖成片的口播片段，按 from 排序，不重叠、不留空 |
| `overlays` | 辅助素材片段，可为空；首版同一时刻最多一个 |
| `captions` | 成片时间的 Remotion Caption 数组，可为空，但正式任务需要字幕时必须填写 |
| `highlights` | 重点文字，可为空；同一时刻最多一个 |
| `chapters` | 按讲解内容划分的段落，可为空；填写时连续覆盖成片 |
| `font` | 可选 `{family, src?}`；src 为 public 内可再分发的字体路径 |

素材对象：`{src, type, durationSeconds?, width?, height?, hasAudio?}`。type 为 `video`、`image` 或 `audio`；视频、音频须提供真实探测的正 durationSeconds 和布尔 hasAudio。记录旋转后的显示尺寸；原始探测记录另存 inventory。口播必须是含音轨的视频；无音轨或单独录音的复杂情况先确认，并适配模板与校验规则后制作。

口播片段：`{id, assetId, from, durationInFrames, sourceStartFrame, volume?}`。支持一条或多条实录，正常速度播放，volume 默认 1，范围 0–1。from/sourceStartFrame 均为非负整数；时长为正整数。

辅助片段：`{id, assetId, from, durationInFrames, sourceStartFrame?, layout, fit?, transition?, fadeFrames?, volume?, rect?}`。

- 只接受图片或视频；视频的 sourceStartFrame 默认 0，volume 默认 0。
- layout 为 `full`、`pip`、`split`。full 覆盖口播画面但不停止口播声音；split 左侧口播、右侧素材；pip 为右上画中画。
- fit 为 `contain`（默认）或 `cover`。不支持拉伸。
- transition 为 `cut`（默认）或 `fade`；fadeFrames 默认 6，须满足 `2 × fadeFrames ≤ durationInFrames`。仅淡入淡出素材画面，不自动淡化或重叠音轨。
- rect 可选，仅用于 pip，单位为输出像素：`{x,y,width,height}`。必须位于画布内；另行检查遮挡。

Caption 遵循 Remotion 类型：`{text, startMs, endMs, timestampMs, confidence}`。timestampMs 为数字或 null，confidence 为 0–1 或 null。使用真实语音对齐后的**成片毫秒时间**；按 startMs 排序，无重叠。文本最多两行，避免过长；模板不会用省略号隐藏字幕。

重点文字：`{id,text,from,durationInFrames}`，显示在顶部安全区。段落：`{id,title,from,durationInFrames,summary?}`；段落元数据不强制生成标题卡。

## 时间映射

所有 `*Frame` 字段都以**合成帧率 fps**计量，包括 sourceStartFrame；不要把源视频原生帧号直接填入。

源时间 s 秒 → `round(s × fps)`。以明确的边界量化切点，再用“结束帧减起始帧”计算时长，避免累计舍入漂移。源视频帧率不同也先换成秒；遇可变帧率或偏移问题先验证，必要时保留原件并制作规范化工作副本。

对于口播片段，源字幕时间 `sourceMs` 映射为：

`finalMs = from / fps × 1000 + sourceMs - sourceStartFrame / fps × 1000`

先与该片段源区间求交，再映射。跨切点字幕按实际语音拆分或合并，删除被剪走部分；辅助素材和重点文字也映射到最终时间。区间均为左闭右开 `[start, end)`。

## 最小可渲染示例

以下数值仅说明格式；实际项目需用真实素材与对齐结果替换。

```json
{
  "timeline": {
    "version": 1,
    "width": 1920,
    "height": 1080,
    "fps": 30,
    "durationInFrames": 90,
    "assets": {
      "talk": {"src": "media/talk.mp4", "type": "video", "durationSeconds": 8, "hasAudio": true, "width": 1920, "height": 1080}
    },
    "segments": [
      {"id": "intro", "assetId": "talk", "from": 0, "durationInFrames": 90, "sourceStartFrame": 30}
    ],
    "overlays": [],
    "captions": [
      {"text": "字幕根据实际录音对齐", "startMs": 100, "endMs": 2500, "timestampMs": null, "confidence": null}
    ],
    "highlights": [],
    "chapters": [{"id": "chapter-1", "title": "开场", "from": 0, "durationInFrames": 90}]
  }
}
```
