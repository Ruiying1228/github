# 制作与检查

## 环境

1. 先检查已有项目、Node.js、包管理器、Remotion 和转写工具。桌面环境的 PATH 可能不包含应用捆绑的运行时；可通过 `load_workspace_dependencies` 查询，不硬编码某次运行时路径。包管理器缺失时复用应用捆绑 pnpm；不要因此改动用户全局配置。
2. 搜索可用 skill 的 `remotion` / `remotion-best-practices`，读取入口及相关规则。本机发现过的临时插件路径不作为长期依赖；找不到时参考模板及 https://www.remotion.dev/docs 。优先现有已锁定版本，模板采用经过测试的统一版本；升级时保持所有 Remotion 包版本一致，并重跑检查。
3. FFmpeg/FFprobe 可直接用本地程序，或在项目安装 Remotion 后运行 `pnpm exec remotion ffmpeg` / `pnpm exec remotion ffprobe`。无需为了这两个命令强制安装系统级 FFmpeg。
4. 转写优先已有时间字幕或本地工具。若采用 Remotion Whisper.cpp，按官方 `install-whisper-cpp` 文档检查编译环境、磁盘和多语言模型；不要重复下载已有模型。新增付费服务、上传私有素材或大额下载前先解决必要的选择。这里不内置语音服务凭证，也不假定已安装转写模型。
5. 优先复用可用的 Chrome / Chromium 或已缓存的 Headless Shell；需要时为渲染命令添加 `--browser-executable=浏览器可执行文件路径`。没有合适浏览器再运行 `pnpm exec remotion browser ensure`，下载失败时报告具体缺项，不反复重下。

## 素材与剪辑

- 建立 inventory：原路径、工作副本路径、媒体类型、音轨、时长、显示尺寸、旋转、帧率。目录扫描覆盖常见图片、音频、视频，其他文件单独识别。保留原件，素材使用稳定文件名；相同名字的不同文件避免覆盖。
- 阅读全部脚本；对所有视频按内容采样并听取全部相关口播，标记每条素材包含的内容、可用区间和限制。若只能抽帧而不能听取，明确标注，不能声称读懂全部声音。
- 对口播建立逐句时间戳并校正专名、数字。脚本用于内容参照，实录用于时间和实际措辞；用户未授权时不把未说出的脚本句子写成已说出的字幕。
- 每个章节记录“讲什么、源区间、成片区间、何时需要辅助证据”。辅助素材应解释当前句子，图片停留到能读懂，录屏保留关键点击前后上下文。可用素材不足以支持某处要求时先问，不插入无关图片。
- 口播正常速度、单一声音主线；默认不加背景音乐和音效。辅助素材原声默认关闭。用户要求演示原声时，可安排静默讲解间隙、压低口播或单独片段，并实际试听。
- 转场优先硬切；短淡入淡出用于辅助素材出入。不要为了转场重叠口播，避免回声和总时长变化。不要使用炫目闪光、频繁缩放、弹跳字幕或与讲解无关的装饰动画。
- 默认字幕在底部安全区，两行以内，1080P 约 40–48px，使用高对比文字和适度底色；以真实画面检查人脸、产品按钮、操作区域遮挡。需调整位置时在复制的项目中修改组件并复验。
- 中文字体先确认实际可用。便携项目优先使用用户提供或允许再分发的本地字体，通过 timeline.font 指定并等待加载；不要未经检查把 macOS 专有字体复制进交付项目。仅依赖系统字体时在交付记录中写明依赖。

## 项目与命令

将技能的 `assets/remotion-template/` 复制为任务的 `work/project/`，将用户素材整理到 `public/media/`，从模板开始编辑，不在技能安装目录安装依赖。已存在合适的 Remotion 项目可直接复用并适配相同时间约定。

以下命令在项目中执行；`SKILL_DIR` 设为本技能真实目录。包管理器可按环境替换。示例 `timeline.json` 位于项目根，包含 `{ "timeline": ... }`。

```bash
pnpm install --frozen-lockfile
python3 "$SKILL_DIR/scripts/inspect_media.py" public/media --public-dir public --ffprobe-cmd 'pnpm exec remotion ffprobe' --out inventory.json
python3 "$SKILL_DIR/scripts/validate_timeline.py" timeline.json --public-dir public --srt captions.srt
pnpm run typecheck
pnpm exec remotion still src/index.ts TalkingVideo work/check.png --props=timeline.json --frame=30
pnpm exec remotion render src/index.ts TalkingVideo work/check.mp4 --props=timeline.json --frames=0-89 --codec=h264
pnpm exec remotion render src/index.ts TalkingVideo final.mp4 --props=timeline.json --codec=h264 --audio-codec=aac --pixel-format=yuv420p
python3 "$SKILL_DIR/scripts/check_render.py" final.mp4 --timeline timeline.json --out-dir qa --ffprobe-cmd 'pnpm exec remotion ffprobe' --ffmpeg-cmd 'pnpm exec remotion ffmpeg'
```

示例帧号根据实际时长修改；预览至少覆盖口播裁切点、字幕最密处、每种素材布局和转场。模板使用 `@remotion/media` 的 Video；trimBefore 以合成帧计，Sequence 限定时长，持续口播音频不因布局变化重新挂载。

## 成片检查

自动脚本检查尺寸、帧率、编码、时长和音轨，在 FFmpeg 支持时执行黑帧和静音检测，并提取首尾、切点和素材出现处的 PNG、带声音的检查片段和单声道 WAV。Remotion 自带 FFmpeg 可能缺少 blackdetect，此时脚本会记录需人工检查。黑帧/静音检测结果是疑点，不能自动判断都是错误。片段默认有数量上限，报告会标明未抽取的边界；长片应补看其他切点。

必须实际确认：

- 全部字幕内容、出现时机及消失时机，尤其首句、末句、专名和裁切后的第一句。
- 所有辅助素材是否对应当前讲解，有无暴露无关区域或遮挡关键操作。
- 每种布局、中文字体、最长字幕、各口播接缝的画面比例、裁切及转场。
- 用原始口播与成片的相同源时刻对比可见动作和声音；检查片头、中间、片尾及每个口播切点，不能仅比较音视频流时长就认定同步。
- 声音无重复、无无意插入的素材原声，无裁切导致的吞字、长静音或音量突变。

若无可用播放或音频理解能力，保留对应 `pending` 项，向用户提供可播放检查片段；不把未验证项改为通过。对已检查项在 qa 记录中注明方法、时间点、结果与修复；无需反复运行无关检查。

## 交付

用户输出目录包含 `final.mp4`、`captions.srt`、`project/`（源码、timeline、素材、包锁文件）、`inventory.json` 和简短 `editing-notes.md`。检查材料可保留在 work/，用户需要时附带。项目应能在重新安装锁定依赖后渲染，剔除 node_modules、缓存、凭证与临时日志；素材或字体因权限无法附带时明确列出需用户自行补充的路径，不称为完全自包含。
