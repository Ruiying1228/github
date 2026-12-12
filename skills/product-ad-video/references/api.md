# 接口与配置

依据：用户提供的《GPT Image 2 - 2.5 图片接口文档-2.md》（文内更新日 2026-11-09）、《Minimax H3接口文档-2.md》以及两份仅含端点和密钥的 DOCX。这里保留实际用到的合同，不把其中声称的官方新模型或价格当作已核实的当前事实。未进行外部文档核验。

## 配置

根地址 `https://api-hk.aihge.com`，SDK base_url 仅添加一次 `/v1`。认证 `Authorization: Bearer …`。Key 不放 URL，不传到 CDN、重定向站点或其他主机。

- 图片：每次通过 `image_cli.sh` source `~/.codex/imagegen/env`，沿用 `OPENAI_API_KEY`，强制设置 `OPENAI_BASE_URL=https://api-hk.aihge.com/v1`，使用全局配置的 Python 和 bundled CLI。默认 `gpt-image-2`，不得静默升级或回退。
- 视频：`~/.codex/product-ad-video/env` 是权限 0600 的 dotenv 文件，由 `setup_local.py` 从用户指定的 DOCX 提取 Key；通过安全解析加载，不执行其中代码。变量 `PRODUCT_AD_VIDEO_API_KEY`、`PRODUCT_AD_VIDEO_BASE_URL`。加载该文件优先于继承环境，避免旧会话的 Key 覆盖。`PRODUCT_AD_VIDEO_GROUP` 可为空，按实际账户选择 `per-video` 或 `per-second`。
- 本地视频工具：优先 `PRODUCT_AD_FFMPEG`，否则 PATH 的 ffmpeg，再尝试本 skill 专用环境的 `imageio_ffmpeg`。可通过 `~/.codex/product-ad-video/venv/bin/python` 运行所有辅助命令。
- 换机器时重新配置密钥；分发 skill 文件不包含任何有效密钥。不要复制原始 DOCX 到 skill。`setup_local.py` 不覆盖已有配置；确需轮换先审查并由用户授权。

## 图片

`POST /v1/images/edits`（商品参考）或 `/v1/images/generations`（确实无参考时）。本 skill 通过原 imagegen CLI 调用，不另写图片 SDK 客户端。输入 PNG/JPEG/WebP，单文件小于20 MiB，最多16张且实际受渠道限制。输出 PNG，`n=1`，`quality=high`，不传 input_fidelity。常用1536x864或864x1536；尺寸两边为16倍数、总像素655360–8294400、边长至多3840、长宽比不超过3。

接口标准返回 `data[].b64_json`。当前 bundled CLI 只保存 Base64 结果；若渠道仅返回 `data[].url`，包装器把当前响应的 URL 结果暂存到原输出旁 `.response.json`（0600）后安全停止，按该 URL GET 恢复，不能重发生成。下载后删去临时响应，禁止将此文件纳入交付。

图片 POST 发生超时、连接中断、5xx：状态未知，不自动重发，不切换域名。包装器关闭 SDK 自动重试，每次调用只执行一次 POST。通信超时为600秒；工具调用应使用异步会话并保持进度沟通。

## MiniMax H3

| 操作 | 请求 |
| --- | --- |
| 创建 | POST `/v1/videos` |
| 状态 | GET `/v1/videos/{id}` |
| 下载 | GET `/v1/videos/{id}/content` |

模型/分组参数、输入上限、首尾帧与高级模式是否已实现，统一查 [模型与执行能力](capabilities.md)。本文件只负责认证、请求路径、错误和恢复，不重复维护能力数值。

响应接受 `id` 或 `task_id`；受理后立即落盘。终态以 `status=completed` 为准，progress=100不表示成功。failed停止，manual_review停止并保留任务号，未知状态最多3次。每次状态查询5–10秒，累计30分钟上限，到时仍可凭原 ID 恢复。

创建 POST 不重试。超时/中断/5xx 或缺任务号，保留 `submission_unknown`，请平台确认；这不是失败后可重新收费提交的证据。GET 可重试同一任务，不重新生成。下载用原 Key 的固定 content 接口；只在同源发送认证，跨域重定向取消认证。先保存 `.part`，验证 MP4 文件头与解码，再原子改名。元数据仅参考，实际时长与尺寸以下载文件为准。

文档提到按条5元/条，这是文档报价而非实时报价；不得用它向用户承诺当前费用。
