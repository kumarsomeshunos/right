import assert from 'node:assert/strict'
import { mkdirSync, mkdtempSync, rmSync, symlinkSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import path from 'node:path'
import test, { type TestContext } from 'node:test'
import { cutIntoPieces, findFolder, Folders } from '../src/main/folders.ts'
import type { Folder } from '../src/shared/types.ts'

/** A folder on disk with these files in it. */
function folderWith(t: TestContext, files: Record<string, string | Buffer>): string {
  const outside = mkdtempSync(path.join(tmpdir(), 'right-'))
  t.after(() => rmSync(outside, { recursive: true }))
  const folder = path.join(outside, 'garden')
  mkdirSync(folder)
  for (const [name, content] of Object.entries(files)) {
    mkdirSync(path.dirname(path.join(folder, name)), { recursive: true })
    writeFileSync(path.join(folder, name), content)
  }
  return folder
}

function open(t: TestContext) {
  const changes: Folder[][] = []
  const folders = new Folders((list) => changes.push(list))
  t.after(() => folders.close())
  return { folders, changes, files: (words: string) => folders.search(words).map(({ file }) => file) }
}

const inGarden = (...names: string[]) => names.map((name) => path.join('garden', name))

test('a question finds the file that is about it', async (t) => {
  const folder = folderWith(t, {
    'plants.md': 'Tomatoes need six hours of sun.',
    'notes/money.txt': 'We can spend 400 on paths.',
    'budget.md': 'See the table.'
  })
  const { folders, changes, files } = open(t)
  await folders.add(folder)
  assert.deepEqual(files('How much sun does a tomato need?'), inGarden('plants.md')) // tomato finds tomatoes
  assert.deepEqual(files('What is the budget?'), inGarden('budget.md'))
  assert.deepEqual(files('PATHS'), inGarden('notes/money.txt'))
  assert.deepEqual(changes, [
    [{ path: folder, state: 'reading', files: 0, skipped: 0 }],
    [{ path: folder, state: 'ready', files: 3, skipped: 0 }]
  ])
})

test('Hindi is found in both ways of writing it', async (t) => {
  const { folders, files } = open(t)
  await folders.add(folderWith(t, { 'a.md': 'बगीचे का बजट चार सौ है।', 'b.md': 'Paani subah dena hai.' }))
  assert.deepEqual(files('बजट कितना है?'), inGarden('a.md'))
  assert.deepEqual(files('Paani kab dena hai?'), inGarden('b.md'))
})

test('words that say nothing find nothing', async (t) => {
  const { folders, files } = open(t)
  await folders.add(folderWith(t, { 'a.md': 'What do you think about this? Kya hai yeh?' }))
  for (const words of ['What do you think?', 'kya hai yeh', '', '?!', '" OR *']) assert.deepEqual(files(words), [])
})

test('search signs in a question are only text', async (t) => {
  const { folders, files } = open(t)
  await folders.add(folderWith(t, { 'a.md': 'budget' }))
  for (const words of ['budget"', 'budget*', 'NEAR(budget', 'text: budget - (', '"budget" AND']) assert.deepEqual(files(words), inGarden('a.md'))
})

test('secrets, hidden files and links are left out, and unreadable files are counted', async (t) => {
  const folder = folderWith(t, {
    'plan.md': 'rosebush',
    '.env': 'rosebush',
    '.git/config': 'rosebush',
    'node_modules/pack/readme.md': 'rosebush',
    'server.key': 'rosebush',
    'scan.pdf': Buffer.from([0x25, 0x50, 0x44, 0x46, 0xff, 0xfe, 0x00]),
    'zeros.dat': 'rosebush\0',
    'huge.csv': 'rosebush\n'.repeat(120_000)
  })
  writeFileSync(path.join(folder, '..', 'private.md'), 'rosebush')
  symlinkSync(path.join(folder, '..', 'private.md'), path.join(folder, 'link.md'))
  symlinkSync(path.join(folder, '..'), path.join(folder, 'up'))
  const { folders, changes, files } = open(t)
  await folders.add(folder)
  assert.deepEqual(files('rosebush'), inGarden('plan.md'))
  assert.deepEqual(changes.at(-1), [{ path: folder, state: 'ready', files: 1, skipped: 4 }])
})

test('a removed folder is no longer found, and can be added again', async (t) => {
  const folder = folderWith(t, { 'a.md': 'rosebush' })
  const { folders, changes, files } = open(t)
  await folders.add(folder)
  await folders.add(folder) // twice changes nothing
  folders.remove(folder)
  assert.deepEqual(files('rosebush'), [])
  assert.deepEqual(changes.at(-1), [])
  await folders.add(folder)
  assert.deepEqual(files('rosebush'), inGarden('a.md'))
})

test('a folder removed while it is being read leaves nothing behind', async (t) => {
  const folder = folderWith(t, Object.fromEntries(Array.from({ length: 50 }, (_, i) => [`${i}.md`, 'rosebush'])))
  const { folders, changes, files } = open(t)
  const reading = folders.add(folder)
  folders.remove(folder)
  await reading
  assert.deepEqual(files('rosebush'), [])
  assert.deepEqual(changes.at(-1), [])
})

test('opening another session while reading is safe', async (t) => {
  const folder = folderWith(t, { 'a.md': 'rosebush' })
  const changes: Folder[][] = []
  const folders = new Folders((list) => changes.push(list))
  const reading = folders.add(folder)
  folders.close()
  await reading
  assert.equal(changes.length, 1)
})

test('a folder that is gone says so', async (t) => {
  const { folders, changes } = open(t)
  await folders.add(path.join(tmpdir(), 'right-does-not-exist'))
  assert.equal(changes.at(-1)![0].state, 'missing')
})

test('a folder with too many files is read in part', async (t) => {
  const folder = folderWith(t, Object.fromEntries(Array.from({ length: 2_001 }, (_, i) => [`${i}.md`, 'rosebush'])))
  const { folders, changes } = open(t)
  await folders.add(folder)
  assert.deepEqual(changes.at(-1), [{ path: folder, state: 'partial', files: 2_000, skipped: 0 }])
})

test('long files are cut between lines or words, and nothing is lost', () => {
  const text = `# Heading\n\n${'word '.repeat(500)}\n${'line\n'.repeat(500)}${'x'.repeat(2_500)}`
  const pieces = cutIntoPieces(text)
  assert.ok(pieces.every((piece) => piece.length <= 1_000))
  assert.ok(pieces[0].startsWith('# Heading\n\nword'))
  assert.equal(pieces.join('').replace(/\s/g, ''), text.replace(/\s/g, ''))
  assert.deepEqual(cutIntoPieces(' \n '), [])
})

test('a pasted path can have quotes around it', async (t) => {
  const folder = folderWith(t, { 'a.md': 'rosebush' })
  for (const pasted of [folder, ` ${folder}/ `, `'${folder}'`, `"${folder}"`]) assert.equal(await findFolder(pasted), folder)
  for (const pasted of ['garden', path.join(folder, 'a.md'), path.join(folder, 'nothing')]) {
    await assert.rejects(findFolder(pasted), /Not a folder on this computer/)
  }
})
