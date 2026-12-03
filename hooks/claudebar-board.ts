// Rebuilds board.html from every ponytail band ledger, the same way the
// ponytail band's own "board" button does.
// usage: bun claudebar-board.ts <ponytail board.ts> <ledger dir>
import { readdirSync, readFileSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'

const [boardTs, dir] = process.argv.slice(2)
const { boardHtml, tasksFrom } = await import(boardTs)
const texts = readdirSync(dir).filter(f => f.endsWith('.csv')).map(f => readFileSync(join(dir, f), 'utf8'))
writeFileSync(join(dir, 'board.html'), boardHtml(texts.flatMap(tasksFrom), Date.now()))
