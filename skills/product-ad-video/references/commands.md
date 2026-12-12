# 命令与任务格式

设 `SKILL` 为本 skill 的绝对目录，`PY` 为 `~/.codex/product-ad-video/venv/bin/python`，`JOB` 为本次制作目录。命令中的变量由代理替换为实际路径；用户无需手工运行。`plan.json` 内保留创意方案细节，下面列出脚本必要字段。

```json
{
  "group": "per-video",
  "target_seconds": 10,
  "fps": 30,
  "ratio": "9:16",
  "width": 1080,
  "height": 1920,
  "resolution": "768p",
  "creative": "经用户确认的商品、卖点、镜头、文案、声音与预算方案",
  "segments": [
    {
      "id": "s01",
      "generate_seconds": 10,
      "keep_frames": 300,
      "prompt": "@图1 中的商品保持包装形状和商标，镜头缓慢推进，柔和侧光扫过表面。",
      "frames": ["frames/s01.png"]
    }
  ]
}
```

图片尚未生成时允许先保存上述相对路径。第一步起草并确认实际视频 `prompt`，以及可选的共用视觉基准、每镜图片提示词和文案/声音说明，扩展字段保存在 `creative` 或各段中，脚本不会把扩展字段自动发送给模型。图片提示词执行时导出到 `prompts/`。`approve-plan` 不要求图片存在；`approve-frames` 要求真实图存在。审核机制依赖真实用户确认，`--note` 记录确认内容与消息定位。不要由代理自行编造确认。

```bash
"$PY" "$SKILL/scripts/ad_video.py" doctor
"$PY" "$SKILL/scripts/ad_video.py" split --seconds 31.2 --fps 30 --group per-video
"$PY" "$SKILL/scripts/ad_video.py" approve-plan --job "$JOB" --note '用户明确确认的原文与消息定位'
sh "$SKILL/scripts/image_cli.sh" edit --job "$JOB" --image '/实际商品图片.png' --prompt-file "$JOB/prompts/s01.txt" --size 864x1536 --quality high --out "$JOB/frames/s01.png"
"$PY" "$SKILL/scripts/ad_video.py" approve-frames --job "$JOB" --note '用户明确确认这批实际图片的消息定位'
```

如在首次确认后必须改 `plan.json`（包括视频提示词），将差异连同实际参考图交用户在第二次确认时一并确认，然后先重新 `approve-plan`、再 `approve-frames`。重记方案会清除旧分镜确认；有已提交视频任务时脚本拒绝改方案，应在新任务目录保留原历史。不能只记录分镜确认却跳过方案指纹更新。

`assets.json` 将本地相对路径映射到用户已授权的存储 URL：

```json
{"frames/s01.png":"https://用户已有存储/真实参考图地址.png"}
```

上例 URL 只是说明结构，不可提交。使用真正可下载的、字节匹配的地址，并将 assets.json 权限设为0600。脚本不保存、打印远程 URL；原始请求中的 URL 不进入状态文件。

```bash
"$PY" "$SKILL/scripts/ad_video.py" check-assets --job "$JOB"
"$PY" "$SKILL/scripts/ad_video.py" submit --job "$JOB" --segment s01 --dry-run
"$PY" "$SKILL/scripts/ad_video.py" submit --job "$JOB" --segment s01
"$PY" "$SKILL/scripts/ad_video.py" status --job "$JOB" --segment s01
"$PY" "$SKILL/scripts/ad_video.py" download --job "$JOB" --segment s01
"$PY" "$SKILL/scripts/ad_video.py" render --job "$JOB"
"$PY" "$SKILL/scripts/ad_video.py" render --job "$JOB" --audio '/用户提供并确认的完整音轨.wav'
```

`--dry-run` 检查确认与请求结构，隐藏 URL，不访问网络、不收费；正式提交还会重新校验所有远程参考图。`status` 一次一个 GET，代理负责5–10秒间隔、有限等待及终态处理。输出 `stop_polling=true` 后不继续自动轮询；completed 后可下载，即使累计生成超过30分钟。

## 恢复

进程中断：读取 state.json，已有 id 就查询和下载原任务。未知提交但从平台记录找到原任务号时，可执行：

```bash
"$PY" "$SKILL/scripts/ad_video.py" adopt-task --job "$JOB" --segment s01 --task-id '平台核实的原任务号' --note '核实来源'
```

没有原任务号时，联系平台核查，不能删除状态再提交。明确 failed 的段若需重试，先取得用户对额外生成费用的同意；创建单独 retry job，复制原确认的未变更方案/参考图并记录重试授权。成功段沿用已下载文件，不重新生成。不得改动旧 state.json 的历史记录来复用 submit。

只生成了 URL 形式的图片响应时：从私有 `.response.json` 获取 URL，使用不带平台 Key 的 GET 下载到原 `--out` 路径，校验为真实图片并视觉检查，然后删除临时响应。不要在聊天里粘贴签名 URL。

## 安装和依赖

`setup_local.py --video-docx '/用户提供的视频密钥.docx'` 将视频 Key 写到外部0600文件，不触碰全局图片配置。需要 Python 3.9+、图片全局环境中的 openai/Pillow、本地 FFmpeg（含 libx264/AAC）；专用 Python 环境可安装 `imageio-ffmpeg` 提供二进制，无需 ffprobe。skill 格式验证另需 PyYAML。

图片包装器使用已安装的 imagegen CLI，保持模型不变并关闭隐式重试。它不会修改全局 CLI 或系统 Python。所有脚本路径支持空格。

每次图片调用需传 `--job` 检查方案确认，且 `--out` 为独立 PNG。输出已存在或旁边有 `.submission.json` 时拒绝新请求。发生未知提交时保留标记并核查平台；不能删除后自动重试。已成功但需在确认预算内做质量修复时，使用新版本文件名（如 s01-v2.png），保存旧版，制作分镜确认前将选中的版本复制到方案约定路径。所有实际参考图最终都要经过第二次确认。
