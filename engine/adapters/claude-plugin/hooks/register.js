// Intelligence sync status for Claude Code.
//
// `intelligence sync` renders this file from the engine's claude-plugin
// template when targets.claude.plugin is true (decision 0022). It is a Claude
// Code mod: a hooks module with no Node.js APIs, reaching the project only
// through the mods API `$`. It asks `intelligence sync --check` whether the
// generated output is current when a session starts and every five minutes,
// shows the answer in one line above the prompt while a check runs or
// something needs attention, and runs `intelligence sync` from a button there
// or the /intelligence command. It registers no tool and never submits a
// prompt: it informs the person, never Claude.

// A cold `sync --check` renders the project in a private copy, which takes
// minutes on Git Bash; a warm one answers from its record in seconds. The
// timeout stays just under the interval, so a slow check is waited for rather
// than reported as a failure. A tick never starts a check while one of ours is
// pending; one abandoned at the timeout can still finish beside the next.
const CHECK_EVERY_MS = 300000
const CHECK_TIMEOUT_MS = 290000
// `$.process.run` allows ten minutes at most, which a full sync may need: it
// first waits for any check holding the project lock (decision 0022).
const SYNC_TIMEOUT_MS = 600000
// Another command holding the project lock is asked again this soon, then
// after doubling pauses until the next one would reach the regular interval:
// from there the regular check, which never stops, asks alone.
const RETRY_MS = 15000
// The spinner Claude Code draws while it works.
const FRAMES = ['·', '✢', '✳', '✶', '✻', '✽', '✻', '✶', '✳', '✢']
const FRAME_MS = 120
// The CLI's refusal when another command holds the project lock.
const LOCK_REFUSAL = /another intelligence sync is (running|starting)/
// The CLI's word that the project was stamped by a newer CLI than itself: a
// warning for a newer minor or patch, after which it checks and syncs as
// usual, and a refusal for a newer major.
const CLI_BEHIND_WARNING = /newer than this CLI's engine/
const CLI_BEHIND_REFUSAL = /IS_STATUS=ahead-of-engine/
// A CLI released before `sync --check` rejects the option on stderr. It does
// not know the plugin either, so a sync by it would remove this file.
const CHECK_UNKNOWN = /unknown option '--check'/
const SYNC_REFUSED = 'Intelligence sync not run'
const UPGRADE_HINT = 'This project needs a newer Intelligence CLI to sync: intelligence upgrade'

// What the last check found. `status` is one of unknown (no verdict yet), ok,
// stale, error, missing-cli or old-cli (a newer major refused, or a CLI
// without `sync --check`); `busy` is true while a sync started from here is
// running.
const state = { status: 'unknown', detail: '', checkedAt: null, busy: false }
// A CLI behind the project is said once a session (decision 0033): when to
// upgrade is the person's call, and the CLI repeats it on every sync.
let behindTold = false
// A check already in flight answers the next caller too, so a timer tick and
// a /intelligence check never run two CLI processes side by side.
let pendingCheck = null
let retry = null
let retryMs = RETRY_MS
let ticker = null
let frame = 0
// The terminal and the Desktop app draw the band above the prompt; elsewhere,
// such as the VS Code extension, the status line under the prompt carries the
// text. The footer under the prompt is Claude Code's own and stays untouched.
let band = false

// The CLI reports its result as one `IS_STATUS=<status> IS_DETAIL=<text>`
// line; everything else on stdout is progress.
function parseStatus(stdout) {
  const match = /^IS_STATUS=(\S+)(?: IS_DETAIL=(.*))?$/m.exec(stdout || '')
  return { status: match ? match[1] : '', detail: match && match[2] ? match[2].trim() : '' }
}

function firstLine(text) {
  const line = (text || '').split(/\r?\n/).find((l) => l.trim() !== '')
  return line ? line.trim() : ''
}

// A failing CLI prints its progress before the reason, so the first line is
// often a banner: prefer the line that says what went wrong.
function reasonLine(text) {
  const line = (text || '').split(/\r?\n/).find((l) => /^\s*ERROR:/.test(l))
  return line ? line.trim().replace(/^ERROR:\s*/, '') : firstLine(text)
}

function errorMessage(err) {
  return String(err && err.message ? err.message : err)
}

function clock(date) {
  const hh = String(date.getHours()).padStart(2, '0')
  const mm = String(date.getMinutes()).padStart(2, '0')
  return hh + ':' + mm
}

// Ends a run of retries: none still waits, and the next held lock starts at
// the shortest pause again.
function resetRetry() {
  if (retry) retry.cancel()
  retry = null
  retryMs = RETRY_MS
}

function setState(status, detail) {
  // A verdict answers what a waiting retry would ask.
  resetRetry()
  state.status = status
  state.detail = detail || ''
  state.checkedAt = new Date()
}

function animating() {
  return state.busy || state.status === 'unknown'
}

// The spinner's sign before a pending line, only where the spinner turns: an
// app that draws the line anyway would show a frozen one.
function sign() {
  return band ? FRAMES[frame] + ' ' : ''
}

// The band's line: one short sentence naming the product, with Claude Code's
// spinner while a check or a sync has not answered yet. The band draws
// nothing for ok and old-cli.
function label() {
  if (state.busy) return sign() + 'Syncing Intelligence…'
  switch (state.status) {
    case 'stale':
      return 'Intelligence needs a sync'
    case 'missing-cli':
      return 'Intelligence CLI not found on PATH'
    case 'error':
      return 'Intelligence check failed'
    default:
      return sign() + 'Checking Intelligence…'
  }
}

// The full sentence: the /intelligence reply, and the status line where no
// band draws. Claude Code prefixes a status line with the plugin's name.
function statusText() {
  if (state.busy) return 'syncing…'
  const at = state.checkedAt ? ' · ' + clock(state.checkedAt) : ''
  switch (state.status) {
    case 'ok':
      return 'up to date' + at
    case 'stale':
      return 'sync needed — run /intelligence sync' + at
    case 'missing-cli':
      return 'CLI not found on PATH'
    case 'old-cli':
      return 'this project needs a newer Intelligence CLI to sync — run: intelligence upgrade'
    case 'error':
      return 'check failed: ' + state.detail + at
    default:
      return 'checking…'
  }
}

// Every state change redraws the band above the prompt; the spinner turns only
// where the band draws, and only while something is pending.
function show($) {
  if (band && animating() && !ticker) {
    ticker = $.clock.every(FRAME_MS, () => {
      frame = (frame + 1) % FRAMES.length
      $.ui.invalidate('ui.render')
    })
  } else if (!animating() && ticker) {
    ticker.cancel()
    ticker = null
  }
  $.ui.status(band || state.status === 'old-cli' ? undefined : statusText())
  $.ui.invalidate('ui.render')
}

function tellBehind($, refused) {
  if (behindTold) return
  behindTold = true
  $.ui.toast(refused ? UPGRADE_HINT : 'This project uses a newer Intelligence CLI; upgrade when ready: intelligence upgrade')
}

// Ask again soon after a command that held the project lock; the verdict
// shown meanwhile is the last one, never a guess. A pause as long as the
// regular interval would only be a second regular check.
function retrySoon($) {
  if (retry || retryMs >= CHECK_EVERY_MS) return
  retry = $.clock.after(retryMs, () => {
    retry = null
    check($)
  })
  retryMs *= 2
}

async function check($) {
  if (state.busy) return
  if (pendingCheck) return pendingCheck
  pendingCheck = runCheck($).finally(() => {
    pendingCheck = null
  })
  return pendingCheck
}

async function runCheck($) {
  let result
  let cwd = ''
  try {
    // The project root, not the shell's cwd: a session started in a
    // subdirectory still checks the project the plugin was rendered for.
    cwd = await $.session.root()
    result = await $.process.run(['intelligence', 'sync', '--check'], { cwd, timeoutMs: CHECK_TIMEOUT_MS })
  } catch (err) {
    // The call rejects when the program cannot start or outlives its
    // timeout; the result arrives whatever the exit code otherwise.
    const message = errorMessage(err)
    if (/failed to start/i.test(message)) setState('missing-cli', message)
    else if (await lockHeld($, cwd)) retrySoon($)
    else setState('error', message)
    show($)
    return
  }
  const parsed = parseStatus(result.stdout)
  const output = (result.stderr || '') + ' ' + (result.stdout || '')
  // A newer minor or patch leaves the CLI's verdict standing, as the CLI
  // itself does; a newer major, or a CLI without `sync --check`, leaves no
  // verdict and no sync to offer.
  const refused = CLI_BEHIND_REFUSAL.test(output) || CHECK_UNKNOWN.test(result.stderr || '')
  if (refused || CLI_BEHIND_WARNING.test(output)) tellBehind($, refused)
  if (refused) setState('old-cli', reasonLine(result.stderr))
  // Exit 0 is up to date and 2 is `out-of-date`, the only verdicts sync
  // --check gives; anything else is the CLI refusing to answer.
  else if (result.exitCode === 0) setState('ok', parsed.detail)
  else if (result.exitCode === 2) setState('stale', parsed.detail || 'sync needed')
  // Another holder of the project lock — someone's sync, or another
  // session's check — is not a fault: the last verdict stays, and the check
  // asks again shortly instead of queueing ahead of a waiting sync.
  else if (LOCK_REFUSAL.test(result.stderr || '')) retrySoon($)
  // A project that needs a migration names the command that applies it on
  // stderr; the status detail only names the versions.
  else if (parsed.status === 'needs-update') setState('error', reasonLine(result.stderr) || 'run intelligence update')
  else setState('error', parsed.detail || reasonLine(result.stderr) || 'exit ' + result.exitCode)
  show($)
}

// A check cut off at its timeout behind another command, or still finishing
// on its own, leaves the project lock in place: that is a command still
// running, not a failed check. The process the timeout abandoned keeps running.
async function lockHeld($, root) {
  if (!root) return false
  try {
    return await $.fs.exists(root + '/.intelligence/sync.lock')
  } catch {
    return false
  }
}

async function runSync($) {
  if (state.busy) return
  // No notice of its own: the check that found the CLI too old has given the
  // session's one (decision 0033), and the reply names the upgrade.
  if (state.status === 'old-cli') return SYNC_REFUSED
  state.busy = true
  show($)
  let outcome
  let cwd = ''
  try {
    // A check of ours still running holds the project lock; the CLI would
    // wait for it too, but waiting here keeps its late answer from landing
    // after the sync's own.
    if (pendingCheck) await pendingCheck
    // Only now is a check that was pending at the start known to refuse.
    if (state.status === 'old-cli') {
      state.busy = false
      show($)
      return SYNC_REFUSED
    }
    cwd = await $.session.root()
    const result = await $.process.run(['intelligence', 'sync', '--compact'], { cwd, timeoutMs: SYNC_TIMEOUT_MS })
    if (result.exitCode === 0) {
      outcome = 'Intelligence sync finished'
    } else {
      const reason = reasonLine(result.stderr) || parseStatus(result.stdout).detail || 'exit ' + result.exitCode
      outcome = 'Intelligence sync failed: ' + reason
    }
  } catch (err) {
    // A sync past its timeout, which includes waiting for a check, keeps
    // running and holding the lock: it has not failed yet.
    if (!/failed to start/i.test(errorMessage(err)) && (await lockHeld($, cwd))) {
      outcome = 'Intelligence sync is still running; the status updates when it ends'
    } else {
      outcome = 'Intelligence sync could not run: ' + errorMessage(err)
    }
  }
  // The check, not the sync's own exit code, decides what the status shows:
  // it is the same judgement the next timer tick would make. Until it answers
  // the status is `checking`, so the band never offers `Sync now` again for
  // the verdict the sync just replaced.
  state.status = 'unknown'
  state.detail = ''
  state.busy = false
  show($)
  $.ui.toast(outcome)
  // Pauses grown before the sync say nothing about a lock held after it.
  resetRetry()
  await check($)
  return outcome
}

export function register(on) {
  on('session.start', async ($, e, next) => {
    // A build without surfaces() draws in the terminal; the band is the default.
    try {
      band = (await $.session.surfaces()).some((s) => s === 'terminal' || s === 'desktop')
    } catch {
      band = true
    }
    // The label shows at once, turning where the band draws, while a cold
    // first check can take minutes.
    show($)
    // Neither the first check nor the timer is awaited: the session must
    // never wait on the CLI.
    check($)
    $.clock.every(CHECK_EVERY_MS, () => check($))
    // Registered last and guarded: a taken name throws, and a hook that
    // throws is skipped from that line on.
    try {
      await $.command.register({
        name: 'intelligence',
        description: 'Show Intelligence sync status or run sync',
        argumentHint: '[sync|check]',
        immediate: true,
      })
    } catch (err) {
      $.ui.log('/intelligence not registered: ' + errorMessage(err), { to: 'debug' })
    }
    return next(e)
  })

  on('command.run', { command: 'intelligence' }, async ($, e) => {
    const args = (e.args || '').trim()
    if (args === 'sync') {
      if (state.busy) return { text: 'a sync started from here is still running' }
      const outcome = await runSync($)
      return { text: outcome + ' — ' + statusText() }
    }
    if (args === 'check') {
      await check($)
      return { text: statusText() }
    }
    if (args === '') {
      const detail = state.detail && state.status !== 'ok' ? ' (' + state.detail + ')' : ''
      return { text: statusText() + detail }
    }
    return { text: 'usage: /intelligence [sync|check]' }
  })

  // The band above the prompt, where Claude Code draws nothing of its own,
  // carries the status while there is something to wait for or act on, and
  // is gone while the project is up to date or its CLI is behind it. It is
  // drawn in the default colors, as Claude Code's own rows there are: a
  // status the person may act on when it suits them is not an alarm.
  on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
    if ((state.status === 'ok' || state.status === 'old-cli') && !state.busy) return next(e)
    const { Box, Text, Button } = $.ui.resolve(e)
    const quiet = animating() || state.status === 'missing-cli'
    const children = [Text({ dimColor: quiet, children: [label()] })]
    // A digit hotkey on the band also fires from an empty prompt, typed and
    // left for a moment; a letter would need the band focused first. Plain,
    // because only a plain button shows its hotkey in the terminal.
    if (state.status === 'stale' && !state.busy) {
      children.push(Button({ key: 'sync', label: 'Sync now', hotkey: '1', plain: true, onPress: () => runSync($) }))
    }
    if (state.status === 'error' && !state.busy) {
      children.push(Text({ dimColor: true, children: ['/intelligence shows why'] }))
    }
    return Box({ flexDirection: 'row', columnGap: 2, children })
  })
}
