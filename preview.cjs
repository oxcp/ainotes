const { createReadStream } = require('node:fs');
const fs = require('node:fs/promises');
const http = require('node:http');
const path = require('node:path');
const { pipeline } = require('node:stream/promises');
const { execFile } = require('node:child_process');
const { promisify } = require('node:util');

const runFile = promisify(execFile);
const shortcutScript = `
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
$shell = New-Object -ComObject WScript.Shell
$link = $shell.CreateShortcut($env:AINOTES_SHORTCUT)
if (!$link.TargetPath) { throw 'Shortcut has no filesystem target.' }
[Console]::Write($link.TargetPath)
`;

async function shortcutTarget(filename) {
    const { stdout } = await runFile('powershell.exe', [
        '-NoLogo', '-NoProfile', '-NonInteractive', '-EncodedCommand',
        Buffer.from(shortcutScript, 'utf16le').toString('base64'),
    ], {
        env: { ...process.env, AINOTES_SHORTCUT: filename },
        encoding: 'utf8', windowsHide: true, timeout: 10000,
    });
    if (!stdout || !path.isAbsolute(stdout)) throw httpError(422, 'Shortcut has no absolute filesystem target.');
    const target = await fs.realpath(stdout);
    if (!isVisible(target.slice(path.parse(target).root.length).split(path.sep))) {
        throw httpError(403, 'Shortcut target is outside the visible documentation tree.');
    }
    return target;
}

function isShortcut(filename) {
    return process.platform === 'win32' && /\.lnk$/i.test(filename);
}

async function visibleTarget(base, parts) {
    const candidate = path.join(base, ...parts);
    const target = await fs.realpath(candidate);
    const relative = path.relative(base, target);
    if (path.isAbsolute(relative) || !isVisible(relative.split(path.sep))) {
        throw httpError(403, 'This path is outside the visible documentation tree.');
    }
    return target;
}

async function resolveDocument(root, parts) {
    let base = root;
    for (let index = 0; index < parts.length; index++) {
        const target = await visibleTarget(base, [parts[index]]);
        if (isShortcut(target)) {
            base = await shortcutTarget(target);
            if ((await fs.stat(base)).isFile()) {
                if (index !== parts.length - 2 || parts[index + 1] !== path.basename(base)) {
                    throw httpError(404, 'Document not found.');
                }
                return base;
            }
        } else {
            base = target;
        }
    }
    return base;
}

const excludedDirectories = new Set(['node_modules', 'tests', '__pycache__', 'venv', 'copilot-worktrees']);
const contentTypes = new Map([
    ['.html', 'text/html'], ['.md', 'text/plain'], ['.js', 'text/javascript'], ['.css', 'text/css'],
    ['.mjs', 'text/javascript'], ['.json', 'application/json'],
    ['.svg', 'image/svg+xml'], ['.png', 'image/png'], ['.jpg', 'image/jpeg'], ['.jpeg', 'image/jpeg'],
    ['.gif', 'image/gif'], ['.webp', 'image/webp'], ['.ico', 'image/x-icon'],
    ['.mp4', 'video/mp4'], ['.webm', 'video/webm'], ['.ogg', 'video/ogg'], ['.pdf', 'application/pdf'],
    ['.woff', 'font/woff'], ['.woff2', 'font/woff2'], ['.ttf', 'font/ttf'],
    ...['.sh', '.ps1', '.bicep', '.yaml', '.yml', '.tf', '.dockerfile', '.py', '.xml', '.txt']
        .map((extension) => [extension, 'text/plain']),
]);

function getContentType(filename) {
    return path.basename(filename).toLowerCase() === 'dockerfile' ? 'text/plain' :
        contentTypes.get(path.extname(filename).toLowerCase());
}

function isVisible(parts) {
    return parts.every((part) => part && !part.startsWith('.') &&
        !excludedDirectories.has(part) && !/[\\:\u0000-\u001f]/.test(part));
}

function httpError(status, message) {
    return Object.assign(new Error(message), { status });
}

async function directoryTree(root) {
    const tree = [];
    let visited = 0;
    async function walk(directory, parts, ancestors) {
        const identity = process.platform === 'win32' ? directory.toLowerCase() : directory;
        if (ancestors.has(identity)) throw httpError(422, 'Shortcut directory cycle detected.');
        const parents = new Set([...ancestors, identity]);
        const entries = await fs.readdir(directory, { withFileTypes: true });
        for (const entry of entries) {
            const segments = [...parts, entry.name];
            if (!isVisible(segments) || entry.isSymbolicLink()) continue;
            if (++visited > 20000 || segments.length > 30) {
                throw httpError(413, 'Local directory tree is too large for the documentation preview.');
            }
            const filename = path.join(directory, entry.name);
            if (entry.isFile() && isShortcut(entry.name)) {
                try {
                    const target = await shortcutTarget(filename);
                    if ((await fs.stat(target)).isDirectory()) {
                        await walk(target, segments, parents);
                    } else {
                        tree.push({
                            type: 'blob',
                            path: [...segments, path.basename(target)].join('/'),
                            previewable: Boolean(getContentType(target)) && !isShortcut(target),
                        });
                    }
                } catch (error) {
                    if (error.status === 413) throw error;
                    console.warn(`Documentation preview shortcut failed (${segments.join('/')}): ${error.message}`);
                    tree.push({
                        type: 'blob', path: segments.join('/'), previewable: false,
                        error: `Shortcut unavailable: ${error.message}`,
                    });
                }
            } else if (entry.isDirectory()) {
                await walk(filename, segments, parents);
            } else if (entry.isFile()) {
                tree.push({
                    type: 'blob',
                    path: segments.join('/'),
                    previewable: Boolean(getContentType(entry.name)),
                });
            }
        }
    }
    await walk(root, [], new Set());
    return { truncated: false, tree };
}

function createPreviewServer({ root = __dirname } = {}) {
    async function handle(request, response) {
        let host;
        try {
            host = new URL(`http://${request.headers.host}`);
        } catch {
            throw httpError(400, 'Invalid request host.');
        }
        if (!['localhost', '127.0.0.1', '[::1]'].includes(host.hostname)) {
            throw httpError(403, 'The documentation preview accepts loopback hosts only.');
        }
        response.setHeader('Cache-Control', 'no-store');
        response.setHeader('X-Content-Type-Options', 'nosniff');
        response.setHeader('X-Frame-Options', 'SAMEORIGIN');
        if (!['GET', 'HEAD'].includes(request.method)) {
            response.setHeader('Allow', 'GET, HEAD');
            throw httpError(405, 'The documentation preview is read-only.');
        }
        const pathname = new URL(request.url, host).pathname;
        const resolvedRoot = await fs.realpath(root);
        if (pathname === '/api/repository-tree') {
            const tree = await directoryTree(resolvedRoot);
            response.setHeader('Content-Type', 'application/json; charset=utf-8');
            response.end(request.method === 'HEAD' ? undefined : JSON.stringify(tree));
            return;
        }
        let parts;
        try {
            parts = decodeURIComponent(pathname === '/' ? '/preview.html' : pathname).slice(1).split('/');
        } catch {
            throw httpError(400, 'Invalid URL encoding.');
        }
        if (!isVisible(parts)) throw httpError(403, 'This path is not available in the documentation preview.');
        const target = await resolveDocument(resolvedRoot, parts);
        const type = getContentType(target);
        if (!type) throw httpError(403, 'This file type is not served by the documentation preview.');
        if (!(await fs.stat(target)).isFile()) throw httpError(404, 'Document not found.');
        response.setHeader('Content-Type', `${type}${type.startsWith('text/') || type === 'application/json' ? '; charset=utf-8' : ''}`);
        if (request.method === 'HEAD') {
            response.end();
            return;
        }
        await pipeline(createReadStream(target), response);
    }
    return http.createServer((request, response) => {
        handle(request, response).catch((error) => {
            if (response.destroyed) {
                if (error.code !== 'ERR_STREAM_PREMATURE_CLOSE') console.error('Documentation preview request failed:', error);
                return;
            }
            if (response.headersSent) {
                console.error('Documentation preview read failed:', error);
                response.destroy();
                return;
            }
            const status = error.status ?? (error.code === 'ENOENT' ? 404 : error.code === 'EACCES' ? 403 : 500);
            if (status === 500) console.error('Documentation preview request failed:', error);
            response.writeHead(status, { 'Content-Type': 'text/plain; charset=utf-8' });
            response.end(status === 500 ? 'Documentation preview request failed.' :
                status === 404 ? 'Document not found.' : error.message);
        });
    });
}

if (require.main === module) {
    const port = process.argv[2] === undefined ? 3000 : Number(process.argv[2]);
    if (!Number.isInteger(port) || port < 0 || port > 65535) {
        console.error('Usage: node preview.cjs [port between 0 and 65535]');
        process.exitCode = 1;
    } else {
        const server = createPreviewServer();
        server.on('error', (error) => {
            console.error(`Local preview could not start: ${error.message}. Try node preview.cjs 3001.`);
            process.exitCode = 1;
        });
        server.listen(port, '0.0.0.0', () => {
            console.log(`Local AI Notes: http://0.0.0.0:${server.address().port}/preview.html`);
            console.log('Listing local files, including uncommitted directories. Refresh directories after adding or deleting files.');
            console.log('Read-only, loopback-only preview. JSON is served; do not keep sensitive configuration in visible paths.');
            console.log('Hidden paths and dependencies/tests are not served.');
            console.log('Node.js 18+; no package installation. Keep this terminal open; press Ctrl+C to stop.');
        });
    }
}

module.exports = { createPreviewServer };
