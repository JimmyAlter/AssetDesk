// scripts/backup.js: copies a live database and prunes old backups.
const test = require('node:test')
const assert = require('node:assert/strict')
const { execFileSync } = require('child_process')
const fs = require('fs')
const os = require('os')
const path = require('path')
const Database = require('better-sqlite3')

const script = path.join(__dirname, '..', 'scripts', 'backup.js')

test('backs up the database and keeps only BACKUP_KEEP copies', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'assetdesk-backup-'))
  try {
    const dbPath = path.join(dir, 'live.db')
    const db = new Database(dbPath)
    db.pragma('journal_mode = WAL')
    db.exec("CREATE TABLE t (x TEXT); INSERT INTO t VALUES ('kept')")

    const out = path.join(dir, 'backups')
    fs.mkdirSync(out)
    for (const stamp of ['20200101T000000Z', '20200102T000000Z']) {
      fs.writeFileSync(path.join(out, `assetdesk-${stamp}.db`), '')
    }
    fs.writeFileSync(path.join(out, 'notes.txt'), 'not a backup')

    // The source stays open, as it would be with the API running.
    execFileSync(process.execPath, [script, out], { env: { ...process.env, DB_PATH: dbPath, BACKUP_KEEP: '2' } })
    db.close()

    const files = fs.readdirSync(out).sort()
    assert.equal(files.length, 3)
    assert.ok(files.includes('assetdesk-20200102T000000Z.db'))
    assert.ok(files.includes('notes.txt'))
    const fresh = files.find((name) => name.startsWith('assetdesk-') && !name.startsWith('assetdesk-2020'))
    const copy = new Database(path.join(out, fresh), { readonly: true })
    assert.equal(copy.prepare('SELECT x FROM t').get().x, 'kept')
    copy.close()
  } finally {
    fs.rmSync(dir, { recursive: true, force: true })
  }
})
