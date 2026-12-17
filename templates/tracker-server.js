#!/usr/bin/env node
/**
 * tracker-server.js
 *
 * Zero-dependency local HTTP workbench server for visa-dossier.
 * Bridges dossier-board.html (<script id="embedded-state">) and dossier-state.json
 * with bidirectional synchronization so the board works both offline (file://)
 * and live with browser + Agent updates (http://127.0.0.1:4580).
 */

const http = require('http');
const fs = require('fs');
const path = require('path');

const PORT = Number(process.env.PORT || 4580);
const HOST = process.env.HOST || '127.0.0.1';
const DIR = process.env.DOSSIER_DIR ? path.resolve(process.env.DOSSIER_DIR) : __dirname;
const HTML_NAME = process.env.DOSSIER_HTML || 'dossier-board.html';
const STATE_NAME = process.env.DOSSIER_STATE || 'dossier-state.json';

const HTML_PATH = path.resolve(DIR, HTML_NAME);
const STATE_PATH = path.resolve(DIR, STATE_NAME);

const EMBEDDED_STATE_RE = /(<script id="embedded-state" type="application\/json">)([\s\S]*?)(<\/script>)/i;

function extractEmbeddedStateFromHtml() {
  if (!fs.existsSync(HTML_PATH)) return null;
  const html = fs.readFileSync(HTML_PATH, 'utf8');
  const match = html.match(EMBEDDED_STATE_RE);
  if (!match) return null;
  return JSON.parse(match[2].trim());
}

function syncEmbeddedHtmlState(stateObj) {
  if (!fs.existsSync(HTML_PATH)) return false;
  const html = fs.readFileSync(HTML_PATH, 'utf8');
  const safeJson = JSON.stringify(stateObj, null, 2).replace(/<\/script>/gi, '<\\/script>');
  const updated = html.replace(EMBEDDED_STATE_RE, `$1\n${safeJson}\n$3`);
  if (updated !== html) {
    fs.writeFileSync(HTML_PATH, updated, 'utf8');
    return true;
  }
  return false;
}

function ensureStateInitialized() {
  if (fs.existsSync(STATE_PATH)) {
    try {
      const existing = JSON.parse(fs.readFileSync(STATE_PATH, 'utf8'));
      syncEmbeddedHtmlState(existing);
      return;
    } catch (err) {
      console.warn('[tracker-server] Existing state JSON invalid, re-seeding from HTML:', err.message);
    }
  }
  const seeded = extractEmbeddedStateFromHtml();
  if (seeded) {
    fs.writeFileSync(STATE_PATH, JSON.stringify(seeded, null, 2), 'utf8');
  }
}

ensureStateInitialized();

const server = http.createServer((req, res) => {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
  res.setHeader('Access-Control-Allow-Headers', 'Content-Type');

  if (req.method === 'OPTIONS') {
    res.writeHead(204);
    res.end();
    return;
  }

  const url = new URL(req.url, `http://${req.headers.host || `${HOST}:${PORT}`}`);
  const decodedPath = decodeURIComponent(url.pathname);

  if (req.method === 'GET' && decodedPath === '/api/health') {
    res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' });
    res.end(
      JSON.stringify({
        ok: true,
        htmlFile: path.basename(HTML_PATH),
        stateFile: path.basename(STATE_PATH),
      })
    );
    return;
  }

  if (
    req.method === 'GET' &&
    (decodedPath === '/' || decodedPath === '/index.html' || decodedPath === `/${path.basename(HTML_PATH)}`)
  ) {
    try {
      const html = fs.readFileSync(HTML_PATH, 'utf8');
      res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' });
      res.end(html);
    } catch (err) {
      res.writeHead(500, { 'Content-Type': 'text/plain; charset=utf-8' });
      res.end(`Unable to read HTML workbench: ${err.message}`);
    }
    return;
  }

  if (req.method === 'GET' && decodedPath === '/api/state') {
    try {
      if (!fs.existsSync(STATE_PATH)) ensureStateInitialized();
      const raw = fs.readFileSync(STATE_PATH, 'utf8');
      res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' });
      res.end(raw);
    } catch (err) {
      res.writeHead(500, { 'Content-Type': 'application/json; charset=utf-8' });
      res.end(JSON.stringify({ ok: false, error: err.message }));
    }
    return;
  }

  if (req.method === 'POST' && decodedPath === '/api/state') {
    let body = '';
    req.on('data', chunk => {
      body += chunk;
      if (body.length > 4 * 1024 * 1024) {
        req.destroy();
      }
    });
    req.on('end', () => {
      try {
        const parsed = JSON.parse(body);
        parsed.updatedAt = new Date().toISOString();
        fs.writeFileSync(STATE_PATH, JSON.stringify(parsed, null, 2), 'utf8');
        const htmlSynced = syncEmbeddedHtmlState(parsed);
        res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8' });
        res.end(JSON.stringify({ ok: true, htmlSynced, updatedAt: parsed.updatedAt }));
      } catch (err) {
        res.writeHead(400, { 'Content-Type': 'application/json; charset=utf-8' });
        res.end(JSON.stringify({ ok: false, error: err.message }));
      }
    });
    return;
  }

  res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
  res.end('Not found');
});

server.listen(PORT, HOST, () => {
  console.log(`Visa Dossier Workbench running at http://${HOST}:${PORT}`);
});
