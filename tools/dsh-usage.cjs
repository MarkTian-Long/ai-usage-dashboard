'use strict';
// DSH session v4, local only. No source paths, model text, ids or exception strings in output.
const fs = require('node:fs');
const path = require('node:path');
const zlib = require('node:zlib');

const num = n => Number.isSafeInteger(n) && n >= 0;
function check(ok) { if (!ok) throw new Error('unsupported or incomplete session'); }
function day(ms) {
  check(num(ms) && ms <= 253402271999999);
  return new Date(ms + 8 * 3600000).toISOString().slice(0, 10);
}
function same(a, b) {
  return a.time === b.time && a.input === b.input && a.cached === b.cached && a.output === b.output;
}

// Node can consume a truncated trailing frame without an error. Walk the RFC 8878
// block headers first so a short frame invalidates this file, not the whole scan.
function frameEnd(buf, at) {
  check(at + 5 <= buf.length && buf.readUInt32LE(at) === 0xfd2fb528);
  const flags = buf[at + 4], single = Boolean(flags & 32);
  check(!(flags & 8));
  at += 5 + (single ? 0 : 1) + [0, 1, 2, 4][flags & 3] + [single ? 1 : 0, 2, 4, 8][flags >>> 6];
  for (;;) {
    check(at + 3 <= buf.length);
    const header = buf.readUIntLE(at, 3), kind = (header >>> 1) & 3;
    check(kind !== 3);
    at += 3 + (kind === 1 ? 1 : header >>> 3);
    if (header & 1) break;
  }
  if (flags & 4) at += 4;
  check(at <= buf.length);
  return at;
}

function parse(buf) {
  let header;
  const entries = new Map();
  const decoder = new TextDecoder('utf-8', { fatal: true });
  for (let at = 0; at < buf.length;) {
    const end = frameEnd(buf, at);
    const buffer = zlib.zstdDecompressSync(buf.subarray(at, end), {
      maxOutputLength: 64 * 1024 * 1024
    });
    at = end;
    for (const line of decoder.decode(buffer).split('\n')) {
      if (!line.trim()) continue;
      const e = JSON.parse(line);
      if (!header) {
        check(e.type === 'session' && e.version === 4 && typeof e.id === 'string' &&
              e.id.trim() && typeof e.isSeeded === 'boolean' && num(e.createdAt));
        day(e.createdAt);
        header = { id: e.id, created: e.createdAt, seeded: e.isSeeded };
        continue;
      }
      check(typeof e.type === 'string' && e.type !== 'session');
      if (e.type !== 'assistant/message') continue;
      check(num(e.time) && num(e.seq));
      // Nested forks may have multiple inherited end-seed markers. Exclude the
      // pre-creation history, never deduplicate unrelated calls by amount alone.
      if (header.seeded && e.time < header.created) continue;
      check(e.time >= header.created);
      const u = e.data?.usage;
      check(u && [u.inputTokens, u.cacheReadTokens, u.cacheWriteTokens,
                  u.outputTokens, u.totalTokens].every(num));
      const input = u.inputTokens + u.cacheReadTokens + u.cacheWriteTokens;
      check(input + u.outputTokens === u.totalTokens);
      const record = { time: e.time, date: day(e.time), input, cached: u.cacheReadTokens,
                       output: u.outputTokens, total: u.totalTokens };
      check(!entries.has(e.seq) || same(entries.get(e.seq), record));
      entries.set(e.seq, record);
    }
  }
  check(header);
  return { ...header, entries, copies: 1, conflict: false };
}

function collect(root, through, disk = fs) {
  const result = { schema: 1, status: 'unavailable', files: 0, skipped: 0, rows: [] };
  if (!root || typeof zlib.zstdDecompressSync !== 'function') return result;
  const groups = new Map();
  const seen = new Set();
  function plain(p) {
    const st = disk.lstatSync(p);
    check(!st.isSymbolicLink());
    return st;
  }
  function consume(file) {
    const st = plain(file);
    check(st.isFile() && st.nlink === 1 && st.size > 0 && st.size <= 128 * 1024 * 1024);
    const fd = disk.openSync(file, 'r');
    let buf;
    try {
      const start = disk.fstatSync(fd);
      check(st.dev === start.dev && st.ino === start.ino && start.nlink === 1);
      buf = disk.readFileSync(fd);
      const end = disk.fstatSync(fd);
      check(buf.length === st.size && end.size === st.size && end.mtimeMs === st.mtimeMs);
    } finally { disk.closeSync(fd); }
    const batch = parse(buf);
    const prior = groups.get(batch.id);
    if (!prior) { groups.set(batch.id, batch); return; }
    prior.copies++;
    if (prior.created !== batch.created || prior.seeded !== batch.seeded) prior.conflict = true;
    for (const [seq, item] of batch.entries) {
      if (prior.entries.has(seq) && !same(item, prior.entries.get(seq))) prior.conflict = true;
      prior.entries.set(seq, item);
    }
  }
  function walk(folder) {
    const st = plain(folder);
    const key = String(st.dev) + ':' + String(st.ino);
    check(st.isDirectory() && !seen.has(key));
    seen.add(key);
    for (const de of disk.readdirSync(folder, { withFileTypes: true })) {
      const p = path.join(folder, de.name);
      const zstd = de.name.toLowerCase().endsWith('.zstd') && !de.isDirectory();
      if (zstd) result.files++;
      try {
        check(!de.isSymbolicLink());
        if (de.isDirectory()) walk(p);
        else if (zstd) consume(p);
      } catch { result.skipped++; }
    }
  }
  try {
    if (through === undefined) through = day(Date.now());
    check(/^\d{4}-\d{2}-\d{2}$/.test(through) &&
          new Date(through + 'T00:00:00Z').toISOString().slice(0,10) === through);
    const base = path.resolve(root);
    for (let p = base; ; p = path.dirname(p)) {
      check(plain(p).isDirectory());
      if (p === path.dirname(p)) break;
    }
    walk(base);
    let session = 0, sum = 0;
    for (const batch of groups.values()) {
      if (batch.conflict) { result.skipped += batch.copies; continue; }
      const dates = new Map();
      for (const record of batch.entries.values()) {
        const date = record.date;
        if (date > through) continue;
        if (!dates.size) session++;
        if (!dates.has(date)) dates.set(date, { date, session, requests: 0,
          input: 0, cached: 0, output: 0, total: 0 });
        const row = dates.get(date);
        sum += record.total;
        check(num(sum));
        row.requests++;
        for (const k of ['input', 'cached', 'output', 'total']) row[k] += record[k];
      }
      for (const row of dates.values()) result.rows.push(row);
    }
    result.rows.sort((a,b) => a.date.localeCompare(b.date) || a.session - b.session);
    result.status = result.skipped ? 'partial' : result.rows.length ? 'ok' : 'empty';
  } catch {
    result.rows = [];
    result.status = 'unavailable';
  }
  return result;
}

module.exports = { collect };
if (require.main === module) process.stdout.write(JSON.stringify(collect(process.argv[2], process.argv[3])));
