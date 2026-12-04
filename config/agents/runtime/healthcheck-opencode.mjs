// Container healthcheck: authenticated GET /global/health must report healthy.
// Reads the password from the Docker secret so it never appears in the process list.
import { readFileSync } from 'node:fs';

try {
  const password = readFileSync('/run/secrets/opencode_server_password', 'utf8');
  const authorization = 'Basic ' + Buffer.from(`${process.env.OPENCODE_SERVER_USERNAME || 'forge'}:${password}`).toString('base64');
  const response = await fetch('http://127.0.0.1:4096/global/health', {
    headers: { authorization },
    signal: AbortSignal.timeout(4000),
  });
  const body = await response.json();
  process.exit(response.ok && body.healthy === true ? 0 : 1);
} catch {
  process.exit(1);
}
