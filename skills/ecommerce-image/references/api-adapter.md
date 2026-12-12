# 生图路由与 API 执行

仅在用户明确要求 API 时读取本文件并使用 API。内置默认流程由 `SKILL.md` 约束。当前环境 API 路径复用已安装 `imagegen` 技能的 bundled CLI，不另写 `api_generate.py`，不修改原 CLI。

## 本机配置

- 模型：`gpt-image-2`，每次显式传入，失败不换模型。
- Base URL：`https://api-hk.aihge.com/v1`，必须含 `/v1`。
- Python：`/Users/wangxiaojie/.codex/imagegen/venv/bin/python`。
- CLI：`/Users/wangxiaojie/.codex/skills/.system/imagegen/scripts/image_gen.py`。
- 受信任的用户环境文件：`/Users/wangxiaojie/.codex/imagegen/env`；每次真实调用重新加载，防止继承旧凭据。禁止读取其内容到对话，禁止 shell trace 和打印环境变量。
- 凭据只从进程环境读取。在子 shell 内先清除继承的 `OPENAI_API_KEY` 与 `ECOMMERCE_IMAGE_API_KEY`，再重新加载受信任环境文件；若文件明确设置 `ECOMMERCE_IMAGE_API_KEY`，将它映射到 CLI 所需的 `OPENAI_API_KEY`，否则用文件里的 `OPENAI_API_KEY`。缺失即停止，不从聊天历史恢复旧密钥。设置 `0600` 文件权限、`0700` 所在目录权限，只限当前用户；不复制到项目或 skill，不自动写入用户 shell 配置。

先确认 Python、CLI、env 和参考图存在。不自动安装依赖或写 env。其他设备路径不可用时定位当前 `imagegen` 安装及用户已配置的环境；不能假装这些本机路径跨环境有效。

## 调用方式

读取 imagegen 的 `references/cli.md` 确认当前参数支持。外部服务是否支持图片编辑、多参考图、尺寸和响应字段须以实际结果为准；未经真实调用不能宣称验证通过。正常使用已有工具先做 `--dry-run` 检查参数，dry-run 不能证明服务兼容性。下例只演示批准后的执行方式；商品参考图应随任务实际传入，多个商品角度可重复 `--image`。

```bash
(
  set +x
  unset OPENAI_API_KEY ECOMMERCE_IMAGE_API_KEY
  . /Users/wangxiaojie/.codex/imagegen/env || exit 2
  if [ -n "${ECOMMERCE_IMAGE_API_KEY:-}" ]; then
    export OPENAI_API_KEY="$ECOMMERCE_IMAGE_API_KEY"
  fi
  if [ -z "${OPENAI_API_KEY:-}" ]; then
    printf '%s\n' 'Missing configured image API key' >&2
    exit 2
  fi
  export OPENAI_BASE_URL="https://api-hk.aihge.com/v1"
  /Users/wangxiaojie/.codex/imagegen/venv/bin/python \
    /Users/wangxiaojie/.codex/skills/.system/imagegen/scripts/image_gen.py edit \
    --model gpt-image-2 \
    --image "/商品原图绝对路径/product.png" \
    --prompt-file "/任务目录/prompts/main-01.txt" \
    --size 1024x1024 --quality medium --output-format png \
    --no-augment --out "/任务目录/images/main-01.png"
)
```

每图将 `prompts.md` 中对应的最终提示词保存为独立纯文本供 CLI 使用；不要将整份带多张图的提示词文档作为单图 prompt。使用 `--no-augment` 避免自动添加未经批准的创意。只有不需要参考素材的新辅助背景等获批任务才使用 `generate`；商品主体图优先 `edit` 加真实原图。输出使用版本文件名，不用 `--force` 覆盖已有素材。

本例没有 `--dry-run`，仅在取得方案批准和 API 授权后执行。参数预检可在同一命令末尾加 `--dry-run`；它仍不替代方案确认。

## 限制与失败

- 只传当前 CLI 与服务支持的尺寸，不承诺所有请求尺寸都原生生成。`gpt-image-2` 不传 `--input-fidelity`；透明底不以切换模型作为静默补救，需另定合成方式。
- 不循环调用、不自动探索其他模型或服务。请求完成但图片质量失败时，按获批修正预算处理。
- 本 CLI 通过 OpenAI SDK 建立客户端，SDK 可能内部重试；调用方不另包自动网络重试循环。超时记录“完成状态未知”，先查返回与本地产物。不能精确控制 SDK 重试/超时时如实说明，不宣称具有不存在的控制参数。
- 鉴权、权限、余额、模型不支持、内容拒绝直接停止，保存脱敏错误摘要。不要整段复制可能包含请求头、签名 URL 或凭据的调试信息。
- 用户指定可配置的其他 API Base URL、超时或精确重试策略时先检查已有 CLI 是否支持；不支持则说明限制，不新写临时 SDK 客户端绕过约定。
