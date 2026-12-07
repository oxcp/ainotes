# Preview AI Notes Locally

> 🌐 语言 / Language: **English** | [中文](preview_CN.md)

Use [preview.html](./preview.html) to browse files in your local repository, including uncommitted files, without pushing to GitHub. The page reads local directories through the HTTP service provided by [preview.cjs](./preview.cjs). Do not open the HTML file directly by double-clicking it.

## Option 1: Start a Local Node Service

Prerequisite: Node.js 18 or later. No npm dependencies need to be installed.

1. Clone the repository into `<AINOTES_CLONE_DIR>` and enter that directory:

   ```bash
   git clone https://github.com/oxcp/ainotes.git "<AINOTES_CLONE_DIR>"
   cd "<AINOTES_CLONE_DIR>"
   ```

   Replace `<AINOTES_CLONE_DIR>` with your actual local directory path. If you already have the repository, go directly to its root directory.

2. Start the preview service:

   ```bash
   node preview.cjs
   ```

3. Open <http://localhost:3000/preview.html> in your browser.

Keep the terminal running; press `Ctrl+C` to stop the service. If port 3000 is already in use, specify another port:

```bash
node preview.cjs 3001
```

Then open <http://localhost:3001/preview.html>.

## Option 2: Run in a Container

Prerequisites: Docker is installed and running, and you can pull the `dhi.io/node:26-alpine-sfw-ent-dev` image. If the registry requires authentication, sign in first. Node.js does not need to be installed on the host.

1. Clone the repository into `<AINOTES_CLONE_DIR>`:

   ```bash
   git clone https://github.com/oxcp/ainotes.git "<AINOTES_CLONE_DIR>"
   ```

> [!IMPORTANT]
> Replace `<AINOTES_CLONE_DIR>` with an actual absolute path. If you already have a clone, you can use its existing directory.

2. Start the container (the multiline command below uses Bash line continuation syntax):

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

   In Windows PowerShell, use the equivalent single-line command:

   ```powershell
   docker run -d --restart unless-stopped -p 3000:3000 -v "<AINOTES_CLONE_DIR>:/preview" --name ainotes-preview --entrypoint node dhi.io/node:26-alpine-sfw-ent-dev /preview/preview.cjs
   ```

   The local repository is mounted at `/preview` inside the container, and host port 3000 maps to service port 3000 in the container. `--restart unless-stopped` automatically starts the container after Docker restarts, unless you have manually stopped it.

> [!TIP]
> If host port 3000 is already in use, choose another available host port when running `docker run`. The mapping uses `-p <host-port>:<container-port>`: change only the host port and keep the container port at 3000. For example, replace `-p 3000:3000` with `-p 3001:3000`.

3. Open <http://localhost:3000/preview.html> in your browser. If you use another host port, adjust the port in the URL accordingly.

View startup logs, stop the container, or start it again:

```bash
docker logs ainotes-preview
docker stop ainotes-preview
docker start ainotes-preview
```

If a container named `ainotes-preview` already exists, start it with `docker start ainotes-preview` instead of running `docker run` again.

## Using the Preview Page

- Drag the divider between the sidebar and reader to adjust the sidebar width (200–720 px, limited by the window width). Focus the divider and use Left/Right arrows for 20 px steps, or Home/End for the minimum/maximum. **Hide sidebar** / **Show sidebar** toggles the file tree without reloading the document and restores the adjusted width. On screens up to 800 px wide, the existing stacked layout remains; dragging is disabled, but hiding/showing still works.

- HTML applications using ES modules (`.mjs`) are supported, including local imports from `vendor`. Selecting an `.mjs` file opens its source in the code reader. Restart the preview service after updating its server code. Applications that fetch external data still require access to those external services.
- Select a Markdown file in the directory tree on the left to display its contents on the right.
- Shell scripts, PowerShell, JSON, Bicep, YAML, Terraform, JavaScript, CSS, Dockerfile (including `.dockerfile` files), Python (`.py`), XML (`.xml`), and plain text (`.txt`) open in the [code reader](./code-viewer.html). Images, videos, PDFs, and other supported media open directly. Unsupported file types are listed as **not previewable**, and their contents are not served.
- Use the search box to filter by directory or filename.
- Use **File types (multi-select)** to select multiple extensions, such as `.md`, `.sh`, and `.yaml`, at once. Types are detected from the local file list and matched case-insensitively; conventional `Dockerfile` filenames have their own **Dockerfile** category, while other files without an extension appear under **No extension**. All types are selected by default. **Select all** restores all types; **Clear** deselects them all. Type selections are combined with the search text and retained when refreshing directories.
- After adding or deleting files, click **Refresh directories** to rescan the directory tree. After editing a document, refresh the page to see the latest content. The container reads the mounted local repository directly; no image rebuild is needed.
- The Markdown reader and Shiki syntax highlighter use external CDN dependencies that require internet access. If highlighting fails, the code reader reports the error and keeps the plain source visible with line numbers.
- The service provides read-only previews, not file editing. Hidden paths, dependency directories, test directories, and symbolic links are not shown.
- **Windows shortcuts (`.lnk`)** are supported when running `node preview.cjs` directly on Windows (using built-in Windows PowerShell and `WScript.Shell`, without npm dependencies). Place a shortcut in a visible repository directory, then refresh directories. A directory shortcut such as `preview/Notes.lnk` exposes its target's visible files under `preview/Notes.lnk/`; a file shortcut exposes only its target file, for example `preview/Guide.lnk/guide.md`. Targets may be outside the repository. Target file types determine the reader and type filters. Use a directory shortcut when Markdown needs sibling documents or images; a file shortcut does not expose its target's siblings.
- Shortcuts only resolve filesystem paths: programs, arguments, and working-directory settings are never executed. **Adding a shortcut makes its target content available through the preview service**, subject to the existing hidden-path, dependency/test-directory, symbolic-link, and file-type restrictions. Broken shortcuts and directory cycles are shown as **shortcut unavailable** (hover for details) and logged in the terminal; other files remain browsable. Refresh after changing a shortcut or its target. `.lnk` resolution is not supported on Linux/macOS or in the Linux container; those files remain not previewable.
- Access the service using `localhost` or `127.0.0.1`; requests with other Host names are rejected. The service listens on `0.0.0.0`, and the Docker command above publishes the port on all host interfaces. To restrict access to the local machine, change the port mapping to `-p 127.0.0.1:3000:3000`.

### Code and JSON Reader

- The code reader uses Shiki with a VS Code-style light theme and line numbers. **Wrap lines** toggles line wrapping; **Copy source** always copies the original file, including its original formatting and line endings.
- TXT uses plain text with line numbers and does not load Shiki. Dockerfile, Python, and XML use their respective language grammars. XML is displayed as literal text, not rendered as an XML document.
- JSON supports **Source**, **Formatted**, and **Tree** views. The tree expands and collapses objects and arrays. Formatting and tree views only change the display; files are never modified.
- Invalid JSON remains readable as source. Selecting a formatted or tree view reports the parsing error instead of silently replacing the content.
- **Open raw** opens the original file in another tab; **Local preview** returns to the directory page with the file selected.
- Source code and JSON are rendered as text and never executed. Highlighting runs in the browser; file contents are not sent to the CDN.
- **JSON access is enabled for visible repository paths, including runtime configuration.** 