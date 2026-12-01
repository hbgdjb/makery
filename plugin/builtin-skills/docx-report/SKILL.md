---
name: docx-report
description: 把 Markdown 笔记生成中文排版规范的 Word .docx，并可调用本机 LibreOffice Kit 转成 PDF；适用于周报、会议纪要、合同草稿。
version: 1
---

# 何时使用

用户要生成、改写或导出 Word 文档（`.docx`），或要求把报告转成 PDF 时使用。纯文字回答不需要本技能。

# 输入整理

1. 先把内容写成 Markdown 文件（建议放在当前工作区，例如 `notes.md`），支持：
   - `#` / `##` / `###` 标题；
   - `-` 项目符号、`1.` 编号；
   - ``` 代码块 ```；
   - `| a | b |` 管道表格；
   - `**加粗**`。
2. 标题优先用 `--title` 传入；不传时脚本会取第一个 `#` 标题。

# 生成 docx

技能目录取本次 `skill` 工具结果里的 `resourceBase.path`；在手机上通常是
`$DSH_HOME/skills/docx-report`。不要假设当前目录就是技能目录。

```bash
SKILL_DIR="$DSH_HOME/skills/docx-report"
python "$SKILL_DIR/scripts/docx_from_markdown.py" notes.md -o report.docx --title "周报"
```

- 脚本只用 Python 标准库（`zipfile`），不需要 pip、不需要联网。
- 输出文件已存在时脚本会覆盖；如果要保守，先换一个文件名。
- 中文排版默认值：A4、正文宋体 10.5pt、1.5 倍行距、标题黑体、表格灰底表头。

# 校验

```bash
ls -l report.docx
python - <<'PY'
import zipfile
with zipfile.ZipFile("report.docx") as z:
    names = set(z.namelist())
    assert "word/document.xml" in names and "[Content_Types].xml" in names
    print("docx OK", len(names), "parts")
PY
```

# 可选：转 PDF

本机自带 LibreOffice Kit CLI（命令 `dsoffice`）：

```bash
dsoffice convert --input "$PWD/report.docx" --output "$PWD/report.pdf"
```

- `--output` 必须是不存在的文件；已存在时请换名。
- 部分 AOSP / 定制 ROM 缺少中文字体，PDF 里可能出现方框或回退字体；docx 本身不受影响。遇到这种情况先告知用户，不要反复重试。
- 转换可能耗时数十秒，命令超时被转后台时，等待完成后再检查产物。

# 交付

告诉用户文件路径和大小；如果生成了 PDF，一并给出。不要把脚本全文或 base64 贴进回答。
