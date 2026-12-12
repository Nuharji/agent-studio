# Pavi in every Studio app

Until now the AI in the Studio apps went through Agent Studio ("Send to Agent Studio"), so Agent Studio had to be
installed. With these two files an app asks **Pavi** itself: Claude Code (`claude -p`) or ChatGPT (OpenAI's Codex CLI,
`codex exec`) runs right from the app with the person's own sign-in, as a Pavi made for just the app's task.

| File | Goes to | |
|---|---|---|
| `../src-tauri/src/pavilink.rs` | `src-tauri/src/pavilink.rs` | Rust: finds `claude` / `codex`, runs a request, reads `Studio/pavi.json` |
| `pavilink.js` | `ui/pavilink.js` | JS: `PaviLink.ask(…)` and the "Ask Pavi" dialog |

Both are the same in every app (like `agentlink.rs` / `agentlink.js`) — change them here and copy them over.

## Adding it to an app
1. Copy the two files. `main.rs`: `mod pavilink;` and in `generate_handler!`:
   `pavilink::pavi_ai_status, pavilink::pavi_ai_ask, pavilink::pavi_ai_stop`.
   (Needs `serde`, `serde_json` and `tauri` — every Studio app has them.)
2. `index.html`: `<script src="pavilink.js"></script>`.
3. Once, with the app's task in a few words:
   ```js
   PaviLink.init({app: 'Markdown Studio', role: 'Texte gegenlesen, zusammenfassen und verbessern', lang: () => lang});
   ```
4. Ask — with the dialog or directly:
   ```js
   PaviLink.dialog({text: selection, files: [path], presets: [{label: 'Gegenlesen', task: 'Lies den Text gegen …'}],
                    actions: [{label: 'Einfügen', run: answer => insert(answer)}]});
   const r = await PaviLink.ask({task: 'Fasse zusammen: …', files: [path]});   // {ok, text, engine}
   ```
5. Apps with their own AI module (Plan Studio's `ai.rs`) can drop the "needs Agent Studio" check and take the engine
   from `pavilink::settings(&app)`.

## Rights
Pavi in an app may only read (the files named, their folders), changes nothing, and uses the internet only with
`web: true`. Claude: `--permission-mode dontAsk`, only Read/Glob/Grep/LS, no settings of the person's own. Codex:
`--sandbox read-only`, no config or rules of the person's own. No key or password is stored.

## The setting
`<config dir>/Studio/pavi.json`, written by Agent Studio (Settings → Pavi; the program paths from Settings → Claude /
ChatGPT), read by the apps and the Pavi app before every request:
```json
{"engine": "chatgpt", "claudeModel": "", "chatgptModel": "", "claude": "", "codex": ""}
```
Without the file: Claude first, else ChatGPT — whichever is there.
