# 本地打包脚本

scripts/package_projects.py 只复制清单内的文件、计算哈希、生成中文归档报告和邮件正文；不登录、不联网、不上传、不发送。浏览器录入由 Playwright CLI 按当前快照进行。

projects.json 格式示例（把示例内容替换为本次实际选中成果）：

~~~json
{
  "recipient": "1312105219@qq.com",
  "subject": "Codex 项目结果",
  "projects": [
    {
      "name": "AI 自动化博客封面",
      "time": "2026-12-09 18:22 +08:00",
      "time_basis": "成果文件修改时间，并非立项时间",
      "summary": "1536×864 科技风封面图",
      "status": "图片完成，尚未上传博客",
      "files": ["/absolute/path/to/cover.png"]
    }
  ]
}
~~~

运行（输出目录必须尚不存在，避免覆盖旧归档）：

~~~bash
python3 <skill-dir>/scripts/package_projects.py --manifest /absolute/path/projects.json --out /absolute/path/new-package
~~~

相对源路径按 projects.json 所在目录解析。先审查选中文件；脚本的敏感文件名过滤只是一层辅助，无法识别文件内容中的密钥。输出附件目录按项目分组，重名文件以顺序编号区分。manifest.json 包含本地源路径，仅用于本地核对，默认不要作为邮件附件上传。

上传清单为 report.md 加 attachments/ 内所有文件。读取 upload-files.json 可取得绝对路径数组，使用 subprocess.run(['playwright-cli','-s=qq-project-drafts','upload',*files])，不要 shell=True。正文从 email-body.txt 读取，用 subprocess 参数数组交给 fill。文件选择器须先在页面打开。

本 Skill 不储存网站登录状态、QQ 密码、图片 API 密钥或邮件历史快照。Skill 安装及脚本测试本身不会打开邮箱或生成新草稿。
