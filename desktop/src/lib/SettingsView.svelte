<script lang="ts">
  import { app, setAppearance, type Appearance } from './app.svelte';
  import { loadEmpathyURL, saveEmpathyURL, checkEmpathyHealth } from './empathy';
  import lock from '../../bench.lock.json';

  const OPTIONS: { id: Appearance; title: string; about: string }[] = [
    { id: 'light', title: 'Pond Day', about: 'Bright teal and cream. The default.' },
    { id: 'system', title: 'Match this computer', about: 'Light or dark with your system.' },
    { id: 'dark', title: 'Night Pond', about: 'Deep teal, never black.' },
  ];
  const isTauri = typeof window !== 'undefined' && '__TAURI_INTERNALS__' in window;

  let sidecarUrl = $state(loadEmpathyURL());
  let sidecarStatus = $state<string | null>(null);
  let testing = $state(false);

  function saveSidecar() {
    sidecarUrl = saveEmpathyURL(sidecarUrl);
    sidecarStatus = sidecarUrl ? 'Saved. Click Test to verify /health.' : 'Cleared. Using built-in phrase table only.';
  }

  async function testSidecar() {
    const cleaned = saveEmpathyURL(sidecarUrl);
    sidecarUrl = cleaned;
    if (!cleaned) {
      sidecarStatus = 'Enter a local address first, e.g. http://127.0.0.1:8772';
      return;
    }
    testing = true;
    sidecarStatus = 'Checking…';
    const res = await checkEmpathyHealth(cleaned);
    testing = false;
    sidecarStatus = res.ok
      ? `Ready (${res.mode ?? 'empathy'}, ${res.emotions?.length ?? 14} emotions). Nothing leaves your network.`
      : `Not reached: ${res.error ?? 'error'}`;
  }
</script>

<div class="body scroll">
  <h2 class="section-title">Appearance</h2>
  <div class="group card list" role="radiogroup" aria-label="Appearance">
    {#each OPTIONS as o}
      <button class="row" role="radio" aria-checked={app.appearance === o.id} onclick={() => setAppearance(o.id)}>
        <span class="mark" class:on={app.appearance === o.id}></span>
        <span class="txt"><strong>{o.title}</strong><span class="small secondary">{o.about}</span></span>
      </button>
    {/each}
  </div>

  <h2 class="section-title">Speech reactions (optional local sidecar)</h2>
  <div class="card about">
    <p class="small secondary">Point Talk at a local <span class="mono">duckbatch/scripts/empathy_server.py</span> instance (for example <span class="mono">http://127.0.0.1:8772</span>). Blank means built-in phrase table only; nothing leaves this computer.</p>
    <div class="sidecar-row">
      <input type="text" bind:value={sidecarUrl} placeholder="http://127.0.0.1:8772"
             aria-label="Local empathy sidecar URL" />
      <button class="btn small plain" onclick={saveSidecar}>Save</button>
      <button class="btn small primary" onclick={testSidecar} disabled={testing}>Test</button>
    </div>
    {#if sidecarStatus}
      <p class="small">{sidecarStatus}</p>
    {/if}
  </div>

  <h2 class="section-title">Keys</h2>
  <div class="card keys">
    <dl>
      <dt>W A S D, arrows</dt><dd>Drive</dd>
      <dt>Esc, Space</dt><dd>Stop</dd>
      <dt>Q · E</dt><dd>Kick left · right</dd>
      <dt>F · X</dt><dd>Pick up · forward roll</dd>
      <dt>C · V · Z</dt><dd>Sit · stand up · hold still</dd>
      <dt>Ctrl+Z · Ctrl+Shift+Z</dt><dd>Undo · redo while posing</dd>
      <dt>Mouse wheel</dt><dd>Zoom the stage</dd>
    </dl>
  </div>

  <h2 class="section-title">About</h2>
  <div class="card about">
    <p><strong>Microduck Studio</strong> 0.2 for {isTauri ? 'desktop' : 'the browser'}.</p>
    <p class="small secondary">Independent project — not made by, endorsed by, or affiliated with Pollen Robotics. The practice duck runs the same physics and trained policies as the iPhone app: duckbench <span class="mono">{lock.duckbench.slice(0, 7)}</span>, {Object.keys(lock.files).length} files pinned by checksum.</p>
    <p class="small secondary">Poses (.duckpose) and motions (.duckintent) are the iPhone app's own file formats. Your poses and motions live on this computer; export them to keep a copy.</p>
  </div>
</div>

<style>
  .body { flex: 1; padding: 0 16px 24px; }
  .sidecar-row { display: flex; gap: 8px; align-items: center; }
  .sidecar-row input { flex: 1; min-width: 0; }
  .list { overflow: hidden; }
  .row { display: flex; align-items: center; gap: 12px; padding: 12px 14px; width: 100%; border: 0; background: transparent;
    text-align: left; cursor: pointer; color: var(--text-primary); border-bottom: 1px solid var(--separator); }
  .row:last-child { border-bottom: 0; }
  .row:hover { background: var(--surface-interactive); }
  .mark { width: 20px; height: 20px; border-radius: 50%; border: var(--edge); background: var(--surface-elevated); flex: none; }
  .mark.on { background: var(--action-teal); box-shadow: inset 0 0 0 4px var(--surface-elevated); }
  .txt { display: flex; flex-direction: column; gap: 2px; }
  .txt strong { font-family: var(--font-rounded); font-weight: 900; }
  .keys { padding: 12px 16px; }
  dl { display: grid; grid-template-columns: auto 1fr; gap: 6px 16px; margin: 0; font-size: 14px; }
  dt { font-weight: 900; font-family: var(--font-rounded); }
  dd { margin: 0; color: var(--text-secondary); }
  .about { padding: 14px 16px; display: flex; flex-direction: column; gap: 8px; }
</style>
