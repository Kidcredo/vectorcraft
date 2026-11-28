# Hosting VectorCraft for the web

`vectorcraft-web-<version>.zip` (from the GitHub release, or `packaging/web/package.sh`) holds a
static site in `vectorcraft-web-<version>/`:

| File | What it is |
|---|---|
| `index.html` | The page. It loads everything through relative URLs. |
| `vectorcraft-web-<hash>.js` | wasm-bindgen glue (generated, ES module) |
| `vectorcraft-web-<hash>_bg.wasm` | The app, about 13 MB, or 5 MB with compression |
| `_headers`, `.htaccess`, `nginx.conf` | Sample server configs for Netlify/Cloudflare Pages, Apache, and Nginx |

There is no server-side code. Upload the folder's contents anywhere that serves static files.

## Docker

> The Docker recipe (`Dockerfile`, `.dockerignore`, and `Caddyfile`) is
> **community-maintained**: it is not built in CI or used for releases, so it can lag behind the
> official web build above. Fixes are welcome.

From the repository root, run:

```sh
docker compose up --build -d
```

Open **http://localhost:8080/**. Docker Compose builds one image containing the compiled
VectorCraft static site and a small Caddy HTTP server. Rust and Trunk are used only during the
image build and are not included in the final runtime image.

Check status and logs:

```sh
docker compose ps
docker compose logs -f vectorcraft
```

Stop and remove the container:

```sh
docker compose down
```

The included `compose.yaml` builds the image locally as `vectorcraft:local`, publishes port
`8080`, and restarts the container unless it has been explicitly stopped. If port 8080 is
already in use, set `PORT=8081` (for example, `PORT=8081 docker compose up --build -d`) and
open **http://localhost:8081/**.

The first build downloads the Rust and WebAssembly toolchain and dependencies, so it can take
several minutes. Subsequent builds reuse Cargo caches. The builder supports Linux amd64 and
arm64. The final container runs Caddy as an unprivileged user, has a read-only root filesystem,
drops Linux capabilities, and exposes a health check at `/healthz`. It serves precompressed
gzip assets, the WebAssembly MIME type, long-lived caching for fingerprinted assets, and an
HTML page that revalidates after deployments.

No Rust installation, Node.js, database, GPU passthrough, persistent volume, or reverse proxy
is required on the host. Artwork and preferences are handled by the browser; export files are
downloaded by the browser.

You can also build and run the image without Compose:

```sh
docker build --load -t vectorcraft:local .
docker run -d --name vectorcraft --restart unless-stopped -p 8080:8080 vectorcraft:local
```

## Any path works

All URLs in `index.html` are relative (`public_url = "./"` in `apps/vectorcraft-web/Trunk.toml`),
so the site works at a domain root (`https://example.com/`), under a prefix
(`https://example.com/tools/vectorcraft/`) and from a CDN bucket. The asset names carry a content
hash, so they can be cached forever. Only `index.html` needs revalidation.

## Required server settings

- **MIME type:** serve `.wasm` as `application/wasm`. Browsers refuse to stream-compile it under
  any other type, and the app then loads slowly or not at all. Serve `.js` as `text/javascript`.
  Most hosts already do both.
- **Compression:** turn on gzip or Brotli for `.wasm`, `.js` and `.html`. That takes the
  download from about 13 MB to about 5 MB. You can also precompress (`brotli -k *.wasm`) and let
  the server send `Content-Encoding: br`.
- **Caching:** `Cache-Control: public, max-age=31536000, immutable` on the hashed `.wasm` and
  `.js` files, and `no-cache` on `index.html`.
- **HTTPS:** WebGPU (and the clipboard) only work in a secure context, which means `https://`
  or `http://localhost`. Over plain HTTP elsewhere, the app falls back to WebGL2.
- **No special isolation headers:** VectorCraft doesn't use `SharedArrayBuffer`, so it doesn't
  need `Cross-Origin-Opener-Policy` or `Cross-Origin-Embedder-Policy`. If your site already sends
  COEP `require-corp`, also send `Cross-Origin-Resource-Policy: same-origin` (or `cross-origin`
  when the files live on a CDN) on the app's files.

Nginx example:

```nginx
location /vectorcraft/ {
    types { application/wasm wasm; text/javascript js; text/html html; }
    gzip on;
    gzip_types application/wasm text/javascript text/html;
    location ~* \\.(wasm|js)$ { add_header Cache-Control "public, max-age=31536000, immutable"; }
    location ~* index\\.html$ { add_header Cache-Control "no-cache"; }
}
```

Local test: `python3 -m http.server 8765` inside the folder, then open http://localhost:8765/.

## Fonts folder

Builds made with craft-fonts (`CRAFT_FONTS_DIR`, all releases) have a `fonts/` folder beside the
wasm: the Arabic fonts the app fetches instead of embedding (about 8 MB, each next to its OFL
licence). Serve it with the rest of the site. Noto Sans Arabic is fetched before the app starts;
the other families load in the background and appear in the font menus as they arrive.

- Serve `.ttf` as `font/ttf` (the browser checks each file's SHA-256, so a wrong type or a
  rewritten file makes the app skip that font and log `web font …` in the console).
- The folder names are the files' SHA-256 prefixes, so `fonts/*` can be cached forever
  (`Cache-Control: public, max-age=31536000, immutable`); `_headers` and `.htaccess` do this.
- Without the folder the app still runs, but Arabic text shows as boxes.

## Embedding in a page (iframe)

```html
<iframe
  src="https://example.com/vectorcraft/"
  title="VectorCraft vector illustration app"
  style="width: 100%; height: 720px; border: 0;"
  allow="fullscreen; clipboard-read; clipboard-write"
  allowfullscreen>
</iframe>
```

- The app fills the iframe and follows its size, so size the iframe and not the app.
- Keyboard shortcuts go to the iframe after the user clicks into it, as with any embedded app.
- **Cross-origin embeds** work. Preferences are kept in the iframe's `localStorage`. Browsers
  that partition or block third-party storage may forget them between visits, and the app
  then starts with defaults.
- **Sandboxed iframes** need at least
  `sandbox="allow-scripts allow-same-origin allow-downloads allow-popups"`. Without
  `allow-same-origin` there's no storage. Without `allow-downloads`, Save and Export (browser
  downloads) are blocked.
- Don't send `X-Frame-Options: DENY` or a `frame-ancestors` CSP that excludes the embedding page.

## Renderer selection and fallback flags

VectorCraft renders with wgpu. It uses **WebGPU** when the browser has it and falls back to
**WebGL2** on its own. URL query flags override this, and they work on the iframe `src` too:

| Flag | Effect |
|---|---|
| *(none)* | WebGPU if available, otherwise WebGL2 |
| `?webgl` | Force the WebGL2 backend (useful when a WebGPU driver misbehaves) |
| `?cpu` | Force the CPU canvas path (slowest, most compatible) |

For example: `<iframe src="https://example.com/vectorcraft/?webgl" ...>`.

A browser with neither WebGPU nor WebGL2 gets a message in place of the app.
