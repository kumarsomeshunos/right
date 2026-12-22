// macOS gives permissions to whatever started a program. Opening the app through `open`
// makes it ask for itself, instead of failing under a terminal that may not ask.
const { spawn } = require('node:child_process')
const path = require('node:path')

const electron = require('electron')
const [command, args] = process.platform === 'darwin'
  ? ['open', ['-n', '-a', path.resolve(electron, '../../..'), '--args', __dirname]]
  : [electron, [__dirname]]
spawn(command, args, { stdio: 'inherit' }).on('exit', (code) => process.exit(code ?? 0))
