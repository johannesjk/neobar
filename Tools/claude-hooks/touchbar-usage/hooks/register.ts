import type { Register } from 'claude-code'

// Writes the usage limits Claude Code reports to ~/.claude/touchbar-status/usage.json.
// Only observes: no prompt, answer or tool call is read, and nothing is sent anywhere.
export const register: Register = on => {
  on('session.measure', async ($, e, next) => {
    // A growing cost or a moved window means that the API just answered, so the numbers are
    // current. Without either, writing would make old numbers look fresh.
    const isFresh = e.changed.includes('rateLimits') || e.changed.includes('cost')
    const limits = e.rateLimits
      .filter(limit => limit.kind === 'five_hour' || limit.kind === 'seven_day')
      .map(({ kind, percentUsed, resetsAt }) => ({ kind, percentUsed, resetsAt }))

    if (isFresh && limits.length > 0) {
      try {
        const folder = `${await $.env.get('HOME')}/.claude/touchbar-status`
        const measuredAt = await $.clock.now()
        // Several sessions may write at once: each its own draft, then one step into place.
        const draft = `${folder}/draft-${await $.session.id()}.json`
        await $.fs.write(draft, JSON.stringify({ measuredAt, limits }))
        await $.fs.rename(draft, `${folder}/usage.json`)
      } catch {
        // The Touch Bar keeps the older numbers with their older time.
      }
    }

    return next(e)
  })
}
