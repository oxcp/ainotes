# 本地预览 AI Notes

> 🌐 语言 / Language: [English](preview.md) | **中文**

通过 [preview.html](./preview.html) 可以浏览本地仓库中的文件，包括尚未提交的文件，无需推送到 GitHub。页面通过 [preview.cjs](./preview.cjs) 提供的 HTTP 服务读取本地目录，不要直接双击 HTML 文件打开。

## 方式一：本地启动 Node 服务

前提：已安装 Node.js 18 或更高版本，无需安装 npm 依赖。

1. 将仓库克隆到本地目录 `<AINOTES_CLONE_DIR>`，并进入该目录：

   ```bash
   git clone https://github.com/oxcp/ainotes.git "<AINOTES_CLONE_DIR>"
   cd "<AINOTES_CLONE_DIR>"
   ```

   请将 `<AINOTES_CLONE_DIR>` 替换为实际的本地目录路径；如果已有仓库，可以直接进入仓库根目录。

2. 启动预览服务：

   ```bash
   node preview.cjs
   ```

3. 浏览器访问：<http://localhost:3000/preview.html>。

保持终端运行，按 `Ctrl+C` 停止服务。如果端口 3000 已被占用，可以指定其他端口：

```bash
node preview.cjs 3001
```

此时访问 <http://localhost:3001/preview.html>。

## 方式二：使用容器启动

前提：已安装并启动 Docker，且能够拉取 `dhi.io/node:26-alpine-sfw-ent-dev` 镜像；如镜像仓库要求认证，请先完成登录。宿主机无需安装 Node.js。

1. 将仓库克隆到本地目录 `<AINOTES_CLONE_DIR>`：

   ```bash
   git clone https://github.com/oxcp/ainotes.git "<AINOTES_CLONE_DIR>"
   ```

> [!IMPORTANT]
> 请将 `<AINOTES_CLONE_DIR>` 替换为实际绝对路径；如果已有仓库，可以使用现有目录。

2. 启动容器（以下多行命令使用 Bash 续行语法）：

   ```bash
   docker run -d \
     --restart unless-stopped \
     -p 3000:3000 \
     -v "<AINOTES_CLONE_DIR>:/preview" \
     --name ainotes-preview \
     --entrypoint node \
     dhi.io/node:26-alpine-sfw-ent-dev \
     /preview/preview.cjs
   ```

   在 Windows PowerShell 中，可使用等价的单行命令：

   ```powershell
   docker run -d --restart unless-stopped -p 3000:3000 -v "<AINOTES_CLONE_DIR>:/preview" --name ainotes-preview --entrypoint node dhi.io/node:26-alpine-sfw-ent-dev /preview/preview.cjs
   ```

   本地仓库挂载到容器的 `/preview`，宿主机端口 3000 映射到容器服务端口 3000。`--restart unless-stopped` 使容器在 Docker 重启后自动启动，除非手动停止。

> [!TIP]
> 如果本地端口 3000 已被占用，可以在执行 `docker run` 时选择其他未占用的本地端口。映射格式为 `-p <本地端口>:<容器端口>`：只修改本地端口，容器侧端口保持 3000。例如，将 `-p 3000:3000` 改为 `-p 3001:3000`

3. 浏览器访问：<http://localhost:3000/preview.html>。如果使用了其它本地端口，相应调整访问端口

查看启动日志或停止、重新启动容器：

```bash
docker logs ainotes-preview
docker stop ainotes-preview
docker start ainotes-preview
```

如果已有名为 `ainotes-preview` 的容器，使用 `docker start ainotes-preview` 启动现有容器，不要重复执行 `docker run`。

## 页面使用说明

- 拖拽左侧栏与阅读区之间的分隔条可调整侧栏宽度（200–720 px，受窗口宽度限制）。聚焦分隔条后，可用左右方向键每次调整 20 px，Home/End 调至最小/最大宽度。**Hide sidebar（隐藏侧栏）** / **Show sidebar（显示侧栏）** 切换文件树，不重新加载文档，重新显示时保留调整后的宽度。屏幕宽度不超过 800 px 时保留原有上下布局，禁用拖拽，但仍支持隐藏/显示。

- 支持使用 ES 模块（`.mjs`）的 HTML 应用，包括从 `vendor` 导入本地模块。单独选择 `.mjs` 文件时，在代码阅读器中显示源码。更新预览服务代码后需要重启服务；应用获取外部数据仍需能够访问相应外部服务。
- 在左侧目录树选择 Markdown 文件，右侧显示文档内容。
- Shell 脚本、PowerShell、JSON、Bicep、YAML、Terraform、JavaScript、CSS、Dockerfile（包括 `.dockerfile` 文件）、Python（`.py`）、XML（`.xml`）和纯文本（`.txt`）使用[代码阅读器](./code-viewer.html)显示。图片、视频、PDF 等已支持的媒体类型直接打开。不支持的文件类型标注 **not previewable（不可预览）**，不提供其内容访问。
- 使用搜索框按目录或文件名筛选。
- 使用 **File types (multi-select)** 同时勾选多个扩展名，例如 `.md`、`.sh` 和 `.yaml`。类型从本地文件列表自动生成，不区分大小写；标准 `Dockerfile` 文件名单独归入 **Dockerfile** 类型，其他无扩展名的文件归入 **No extension**。默认全选；点击 **Select all** 恢复全选，点击 **Clear** 清空选择。类型筛选与搜索关键词同时生效，刷新目录时保留类型选择。
- 新增或删除文件后，点击 **Refresh directories** 重新扫描目录；修改文档后刷新页面查看最新内容。容器方式直接读取挂载的本地仓库，无需重新构建镜像。
- Markdown 阅读器和 Shiki 语法高亮的外部 CDN 依赖需要互联网连接。如果高亮加载失败，代码阅读器会显示错误，并保留带行号的纯文本源码。
- 服务为只读预览，不提供文件编辑功能；隐藏路径、依赖目录、测试目录和符号链接不会显示。
- **Windows 快捷方式（`.lnk`）**：在 Windows 上直接运行 `node preview.cjs` 时支持（使用系统内置 Windows PowerShell 和 `WScript.Shell`，无需 npm 依赖）。将快捷方式放入仓库可见目录后刷新目录。目录快捷方式（如 `preview/Notes.lnk`）将目标目录中的可见文件列在 `preview/Notes.lnk/` 下；文件快捷方式仅开放目标文件，例如 `preview/Guide.lnk/guide.md`。目标可以位于仓库之外，阅读器和类型筛选按目标文件类型处理。Markdown 需要引用同级文档或图片时，请使用目录快捷方式；文件快捷方式不会开放目标文件的同级内容。
- 快捷方式只用于解析文件系统路径，不执行程序、参数或工作目录设置。**添加快捷方式意味着通过预览服务开放其目标内容**，仍遵守隐藏路径、依赖/测试目录、符号链接和文件类型限制。失效快捷方式和目录循环会显示为 **shortcut unavailable（快捷方式不可用）**（悬停查看详情），同时在终端输出原因，不影响其他文件浏览。修改快捷方式或目标后请刷新目录。Linux/macOS 和 Linux 容器不支持解析 `.lnk`，这些文件仍显示为不可预览。
- 请使用 `localhost` 或 `127.0.0.1` 访问，服务会拒绝其他 Host 名称。服务监听 `0.0.0.0`，上述 Docker 命令也会发布到所有宿主机接口；如需限制为本机访问，可将端口映射改为 `-p 127.0.0.1:3000:3000`。

### 代码和 JSON 阅读器

- 代码阅读器使用 Shiki，提供 VS Code 风格的浅色主题和行号。**Wrap lines** 切换自动换行；**Copy source** 始终复制原始文件内容，包括原有格式和换行符。
- TXT 使用带行号的纯文本显示，不加载 Shiki。Dockerfile、Python 和 XML 使用各自的语言语法进行高亮。XML 作为原始文本显示，不渲染为 XML 文档。
- JSON 支持 **Source（源码）**、**Formatted（格式化）** 和 **Tree（树形）** 视图，树形视图可展开或折叠对象与数组。格式化和树形视图只改变显示，不修改文件。
- 无效 JSON 仍可查看源码。选择格式化或树形视图时会明确显示解析错误，不会静默替换内容。
- **Open raw** 在新标签页打开原始文件；**Local preview** 返回目录页面并选中当前文件。
- 源码和 JSON 作为文本显示，不会执行。语法高亮在浏览器内完成，文件内容不会发送到 CDN。
- **已开放仓库可见路径下的 JSON 内容访问，包括运行时配置。** 