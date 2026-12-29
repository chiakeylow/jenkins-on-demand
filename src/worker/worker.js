// Runs after the Cloudflare login. Passes everything to Jenkins.
// If Jenkins is off, it starts the server and shows a waiting page.
const DOWN = new Set([502, 503, 530]); // 530 = the tunnel is not connected

function page(text) {
  const html = `<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width">
<meta http-equiv="refresh" content="8">
<title>Jenkins</title>
<body style="font:18px system-ui;display:grid;place-content:center;min-height:90vh;text-align:center">
<p>${text}</p>
</body>
</html>`;
  return new Response(html, {
    status: 503,
    headers: { "content-type": "text/html; charset=utf-8", "cache-control": "no-store" },
  });
}

export default {
  async fetch(request, env) {
    if (new URL(request.url).hostname !== env.HOSTNAME) {
      return new Response("not found", { status: 404 });
    }

    const response = await fetch(request);

    // Only a person opening a page may start the server. Background
    // refreshes from an old Jenkins tab must not.
    const opened =
      request.method === "GET" && request.headers.get("sec-fetch-mode") === "navigate";
    if (!DOWN.has(response.status) || !opened) return response;

    const wake = await fetch(env.WAKE_URL, {
      method: "POST",
      headers: { "x-wake-secret": env.WAKE_SECRET },
    }).catch(() => null);

    return wake?.ok
      ? page("Jenkins is starting. This takes 1 to 3 minutes.<br>The page refreshes by itself.")
      : page("Could not start Jenkins. Trying again.<br>If this continues, check the Lambda log in AWS.");
  },
};
