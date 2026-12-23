# Use a Windows or Linux GPU from MaiaChat Desktop

The PC runs the inference server and keeps its weights. The Mac sends requests to that server only when you connect and select a remote model. Local API Server and Device Bridge can both stay off. No agent tools, file browsing, desktop control or local model paths travel with a request.

## Set up the PC

1. For chat, load a model in [LM Studio](https://lmstudio.ai/docs/developer/core/server). In Developer → Server Settings, [require authentication and create a token](https://lmstudio.ai/docs/developer/core/authentication) for model listing and inference. Start the server. Leave LAN serving off when the proxy runs on the same PC.
2. Give the PC a name your Mac can resolve, such as `gpu.home.arpa`. For HTTPS, point a reverse proxy at the server’s loopback port. For example, if the server listens on port 1234, this [Caddy configuration](https://caddyserver.com/docs/quick-starts/reverse-proxy) uses an [internal certificate authority](https://caddyserver.com/docs/caddyfile/directives/tls).

   ```caddyfile
   gpu.home.arpa {
       tls internal
       reverse_proxy 127.0.0.1:1234
   }
   ```

   Start Caddy with this Caddyfile. Verify the CA certificate fingerprint directly on the PC before trusting its public root on the Mac. Keep the CA private key on the PC. An existing trusted HTTPS proxy also works. Restrict inbound HTTPS to the Mac or VPN in the PC firewall. Keep the engine port private and leave router port forwarding off.
3. For images or video, run a server implementing the media routes below. Point the proxy at that service. A chat-only server cannot render media. A raw ComfyUI endpoint needs an adapter that implements this contract.

## Connect on the Mac

Open **Local Engines → Remote GPU Settings** or **Settings → Remote GPU**. Enable Remote GPU, enter `https://gpu.home.arpa/v1`, paste the token and choose **Test & Connect**. This tests authenticated discovery without generating anything. Enable the connection again each session. Stored tokens are scoped to the server URL in Keychain. To replace one, disconnect, enter the new token and test it before revoking the old token on the PC. To remove it, disconnect and choose **Forget token**.

Use **Open chat** for a separate conversation. In **Media Studio**, select **Remote GPU** in the Images or Video model menu and enter a text prompt. The node receives the model ID, prompt and output options. Reference files stay local. Queue tracks progress and Library validates and saves results. A cancelled video sends a best-effort cancellation when connected. Check the PC queue after a lost connection. MaiaChat never resubmits interrupted remote work automatically.

HTTP is allowed on loopback for local tests. The separate plaintext switch accepts only literal private IPv4 addresses in 10/8, 172.16/12 or 192.168/16. Anyone with access to that traffic could read the token, prompts and results. Use HTTPS whenever possible. Redirects are refused. Recording Mode hides addresses, credentials, remote model names and chat.

## Service contract

| Request | Expected result |
| --- | --- |
| GET /v1/models | A JSON data array of model IDs. Declare modality as chat, images or videos, or provide a capabilities array. Set status to Ready when available. Unlabelled chat-compatible IDs default to chat. |
| POST /v1/chat/completions | Non-streaming messages with a text reply in choices[0].message.content |
| POST /v1/images/generations | Model, prompt, size and response_format=b64_json. Return a PNG of the requested size in data[0].b64_json. |
| POST /v1/videos | JSON model, prompt, size, seconds and fps. Return an ID and queued, in_progress or completed status. |
| GET /v1/videos/{id} | Same ID, status and optional progress from 0 to 100 |
| GET /v1/videos/{id}/content | MP4 matching the requested dimensions, frame rate and duration |
| POST /v1/videos/{id}/cancel | Cancel the caller’s job |

If the connection fails, check the certificate name and trust chain, then the firewall and token permissions. If a model is absent, check its declared capability and readiness. The desktop listener never re-exports the remote catalogue.

Checked on 21 December 2026 against the linked server documentation and MaiaChat’s Local API handlers. The client tests use loopback, including an authenticated chat, PNG response and asynchronous MP4.
