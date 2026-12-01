// Online backup of the SQLite database with SQLite's backup API, safe while
// the API is running (WAL mode). Keeps the newest BACKUP_KEEP files.
//
//   node scripts/backup.js [target-dir]
//
// DB_PATH picks the database (same default as the server); the target is the
// first argument, BACKUP_DIR, or backend/backups.
const path = require('path')
const fs = require('fs')
const Database = require('better-sqlite3')

const dbPath = process.env.DB_PATH
  ? path.resolve(process.env.DB_PATH)
  : path.join(__dirname, '..', 'data', 'assetdesk.db')
const targetDir = path.resolve(process.argv[2] || process.env.BACKUP_DIR || path.join(__dirname, '..', 'backups'))
const keep = Number(process.env.BACKUP_KEEP || 14)

const main = async () => {
  if (!fs.existsSync(dbPath)) throw new Error(`No database at ${dbPath}`)
  if (!Number.isInteger(keep) || keep < 1) throw new Error('BACKUP_KEEP must be a positive integer')
  fs.mkdirSync(targetDir, { recursive: true })

  const stamp = new Date().toISOString().replace(/[-:]/g, '').replace(/\..+/, 'Z')
  const target = path.join(targetDir, `assetdesk-${stamp}.db`)

  const db = new Database(dbPath, { readonly: true, fileMustExist: true })
  try {
    await db.backup(target)
  } finally {
    db.close()
  }

  // Switch the copy out of WAL so it is a single self-contained file.
  const check = new Database(target)
  try {
    check.pragma('journal_mode = DELETE')
    const result = check.pragma('integrity_check', { simple: true })
    if (result !== 'ok') throw new Error(`Backup failed the integrity check: ${result}`)
  } finally {
    check.close()
  }

  const old = fs.readdirSync(targetDir)
    .filter((name) => /^assetdesk-\d{8}T\d{6}Z\.db$/.test(name))
    .sort()
    .reverse()
    .slice(keep)
  for (const name of old) fs.rmSync(path.join(targetDir, name))

  console.log(`Backed up ${dbPath} to ${target}${old.length ? ` (removed ${old.length} old)` : ''}`)
}

main().catch((err) => {
  console.error(err.message)
  process.exit(1)
})
