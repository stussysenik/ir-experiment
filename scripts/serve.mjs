import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { exec } from 'node:child_process';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const ROOT_DIR = path.resolve(__dirname, '..');
const WEB_DIR = path.join(ROOT_DIR, 'web');

const DEFAULT_PORT = parseInt(process.env.PORT || '3000', 10);
const clients = new Set();

const MIME_TYPES = {
  '.html': 'text/html; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.svg': 'image/svg+xml',
  '.ico': 'image/x-icon',
};

function buildNimApp() {
  return new Promise((resolve, reject) => {
    const env = {
      ...process.env,
      PATH: `${process.env.HOME}/.local/bin:${process.env.HOME}/.nimble/bin:${process.env.PATH || ''}`
    };
    const cmd = `nim js --hints:off -o:${path.join(WEB_DIR, 'app.js')} ${path.join(ROOT_DIR, 'src', 'app.nim')}`;
    exec(cmd, { cwd: ROOT_DIR, env }, (err, stdout, stderr) => {
      if (err) {
        console.error('❌ Build failed:', stderr || stdout || err.message);
        reject(err);
      } else {
        console.log('✓ Nim JS compiled successfully -> web/app.js');
        resolve();
      }
    });
  });
}

function notifyReload() {
  console.log(`⚡ Notifying ${clients.size} client(s) to reload...`);
  for (const res of clients) {
    res.write('data: reload\n\n');
  }
}

let rebuildTimeout = null;
function triggerRebuild() {
  if (rebuildTimeout) clearTimeout(rebuildTimeout);
  rebuildTimeout = setTimeout(async () => {
    try {
      await buildNimApp();
      notifyReload();
    } catch (e) {
      // errors already printed
    }
  }, 150);
}

function watchSourceFiles() {
  const watchDirs = [
    path.join(ROOT_DIR, 'src'),
    path.join(ROOT_DIR, 'fixtures'),
    path.join(WEB_DIR, 'app.css')
  ];

  for (const dir of watchDirs) {
    if (fs.existsSync(dir)) {
      fs.watch(dir, { recursive: true }, (eventType, filename) => {
        if (filename && (filename.endsWith('.nim') || filename.endsWith('.json') || filename.endsWith('.css'))) {
          console.log(`📝 File changed [${eventType}]: ${filename}`);
          triggerRebuild();
        }
      });
    }
  }
  console.log('👀 Watching src/, fixtures/, and web/app.css for changes...');
}

const LIVE_RELOAD_SCRIPT = `
<script>
  (function() {
    let es;
    function connect() {
      es = new EventSource('/dev-reload');
      es.onmessage = function(e) {
        if (e.data === 'reload') {
          console.log('[dev-server] Reloading page...');
          window.location.reload();
        }
      };
      es.onerror = function() {
        es.close();
        setTimeout(connect, 1500);
      };
    }
    connect();
  })();
</script>
`;

function createServer(port) {
  const server = http.createServer((req, res) => {
    const url = new URL(req.url, `http://${req.headers.host || 'localhost'}`);

    if (url.pathname === '/dev-reload') {
      res.writeHead(200, {
        'Content-Type': 'text/event-stream',
        'Cache-Control': 'no-cache',
        'Connection': 'keep-alive',
        'Access-Control-Allow-Origin': '*'
      });
      res.write('data: connected\n\n');
      clients.add(res);

      req.on('close', () => {
        clients.delete(res);
      });
      return;
    }

    let filePath = path.join(WEB_DIR, url.pathname === '/' ? 'index.html' : url.pathname);
    
    // Prevent directory traversal
    if (!filePath.startsWith(WEB_DIR)) {
      res.writeHead(403);
      res.end('Forbidden');
      return;
    }

    fs.stat(filePath, (err, stats) => {
      if (err || !stats.isFile()) {
        res.writeHead(404, { 'Content-Type': 'text/plain' });
        res.end('404 Not Found');
        return;
      }

      const ext = path.extname(filePath).toLowerCase();
      const contentType = MIME_TYPES[ext] || 'application/octet-stream';

      fs.readFile(filePath, (readErr, data) => {
        if (readErr) {
          res.writeHead(500, { 'Content-Type': 'text/plain' });
          res.end('Internal Server Error');
          return;
        }

        if (ext === '.html') {
          let htmlStr = data.toString('utf-8');
          if (htmlStr.includes('</body>')) {
            htmlStr = htmlStr.replace('</body>', `${LIVE_RELOAD_SCRIPT}\n</body>`);
          } else {
            htmlStr += LIVE_RELOAD_SCRIPT;
          }
          res.writeHead(200, { 'Content-Type': contentType });
          res.end(htmlStr);
        } else {
          res.writeHead(200, { 'Content-Type': contentType });
          res.end(data);
        }
      });
    });
  });

  server.on('error', (err) => {
    if (err.code === 'EADDRINUSE') {
      console.log(`Port ${port} in use, trying port ${port + 1}...`);
      createServer(port + 1);
    } else {
      console.error('Server error:', err);
    }
  });

  server.listen(port, '0.0.0.0', () => {
    console.log(`
=====================================================
🚀 IR Runtime Localhost Server is active & listening!
=====================================================
   Local:   http://localhost:${port}
   Network: http://127.0.0.1:${port}
=====================================================
`);
  });
}

async function start() {
  try {
    await buildNimApp();
  } catch (e) {
    console.warn('⚠️ Initial build failed, starting server anyway...');
  }
  watchSourceFiles();
  createServer(DEFAULT_PORT);
}

start();
