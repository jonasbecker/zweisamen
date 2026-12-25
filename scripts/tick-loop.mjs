// Calls the cron endpoint every 5 minutes – the `cron` service in docker-compose.yml (on Vercel: cron-job.org).
const { TICK_URL, CRON_SECRET } = process.env;
if (!TICK_URL || !CRON_SECRET) {
  console.error("[cron] TICK_URL and CRON_SECRET must be set.");
  process.exit(1);
}

async function tick() {
  try {
    const res = await fetch(TICK_URL, { method: "POST", headers: { Authorization: `Bearer ${CRON_SECRET}` }, signal: AbortSignal.timeout(120_000) });
    const body = await res.text();
    if (res.ok) console.log(`[cron] ${body}`);
    else console.error(`[cron] HTTP ${res.status}: ${body.slice(0, 300)}`);
  } catch (error) {
    console.error(`[cron] ${error instanceof Error ? error.message : error}`);
  }
}

await tick();
setInterval(tick, 5 * 60_000);
