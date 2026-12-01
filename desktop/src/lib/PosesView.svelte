<script lang="ts">
  import Icon from './Icon.svelte';
  import {
    app, history, persistPoses, say, startPosing, stopPosing, setJoint, setPose, undoPose, redoPose, go,
  } from './app.svelte';
  import { degrees, download, fromFile, mirrored, readPose, summary, toFile, uniqueName, word, type DuckPose } from './poses';

  let editingId = $state<string | null>(null);
  let name = $state('');
  let about = $state('');
  let fileInput = $state<HTMLInputElement>();
  const DEG = 180 / Math.PI;

  const r = $derived(app.robot);
  const groups = $derived.by(() => {
    if (!r) return [];
    const idx = r.names.map((n, k) => ({ n, k }));
    return [
      { title: 'Head', joints: idx.filter(j => /neck|head/.test(j.n)) },
      { title: 'Left leg', joints: idx.filter(j => j.n.startsWith('left_')) },
      { title: 'Right leg', joints: idx.filter(j => j.n.startsWith('right_')) },
    ];
  });

  async function begin(p: DuckPose | null = null) {
    if (!r) return;
    const ok = await startPosing(p ? fromFile(r, p) : undefined);
    if (!ok) return;
    editingId = p?.id ?? null;
    name = p ? p.name : uniqueName(app.poses, `Pose ${app.poses.length + 1}`);
    about = p?.about ?? '';
  }

  function keep() {
    if (!r || !app.posing) return;
    const n = uniqueName(app.poses, name, editingId);
    if (editingId) {
      const i = app.poses.findIndex(p => p.id === editingId);
      if (i >= 0) app.poses[i] = { ...toFile(r, n, about.trim(), app.posing, app.poses[i].source, editingId), madeAt: app.poses[i].madeAt };
    } else {
      app.poses.unshift(toFile(r, n, about.trim(), app.posing));
    }
    persistPoses();
    say(`Kept as the pose "${n}". Add it to a motion in Motions.`);
    finish();
  }
  function finish() { stopPosing(); editingId = null; }

  function mirrorCopy(p: DuckPose) {
    if (!r) return;
    const n = uniqueName(app.poses, `${p.name} mirrored`);
    app.poses.unshift(toFile(r, n, p.about, mirrored(r, fromFile(r, p)), { kind: 'derived', how: `mirror of ${p.name}` }));
    persistPoses();
    say(`Kept "${n}".`);
  }
  function remove(p: DuckPose) {
    app.poses = app.poses.filter(x => x.id !== p.id);
    persistPoses();
    say(`Deleted "${p.name}".`);
  }
  async function exportAll() {
    for (const p of app.poses) { const t = await download(`${p.name}.duckpose`, p); if (!t) break; say(t); }
  }
  async function importFiles(files: FileList | null) {
    if (!files || !r) return;
    let n = 0;
    for (const f of Array.from(files)) {
      try {
        const p = readPose(r, await f.text());
        p.name = uniqueName(app.poses, p.name);
        if (app.poses.some(x => x.id === p.id)) p.id = crypto.randomUUID().toUpperCase();
        app.poses.unshift(p); n++;
      } catch (err) { say(`${f.name}: ${(err as Error).message}`, 7000); }
    }
    if (n) { persistPoses(); say(`Opened ${n} pose${n === 1 ? '' : 's'}.`); }
    if (fileInput) fileInput.value = '';
  }

  function keydown(e: KeyboardEvent) {
    if (!app.posing) return;
    if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'z') { e.preventDefault(); e.shiftKey ? redoPose() : undoPose(); }
    if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'y') { e.preventDefault(); redoPose(); }
  }
  const rel = (k: number) => Math.round(degrees(app.posing![k] - r!.home[k]));
  const lo = (k: number) => Math.round(degrees(r!.lo[k] - r!.home[k]));
  const hi = (k: number) => Math.round(degrees(r!.hi[k] - r!.home[k]));
</script>

<svelte:window onkeydown={keydown} />

<div class="body scroll">
  {#if !r}
    <p class="muted pad">The practice duck is still loading.</p>
  {:else if app.posing}
    <div class="card editor">
      <label class="field"><span>Name</span><input type="text" bind:value={name} /></label>
      <label class="field"><span>What it is for <em class="muted">(the chat reads this)</em></span>
        <input type="text" bind:value={about} placeholder="right wing raised, for greetings" /></label>
      <p class="small secondary sum">{summary(r, app.posing)}</p>
      <div class="tools">
        <button class="btn small plain icon" onclick={undoPose} disabled={!history.undo} title="Undo (Ctrl+Z)" aria-label="Undo"><Icon name="undo" /></button>
        <button class="btn small plain icon" onclick={redoPose} disabled={!history.redo} title="Redo (Ctrl+Shift+Z)" aria-label="Redo"><Icon name="redo" /></button>
        <button class="btn small plain" onclick={() => setPose(mirrored(r, app.posing!))}><Icon name="mirror" /> Mirror</button>
        <button class="btn small plain" onclick={() => setPose(r.home.slice())}>Standing</button>
      </div>
    </div>

    {#each groups as g}
      <h2 class="section-title">{g.title}</h2>
      <div class="card joints">
        {#each g.joints as j}
          <div class="joint" class:on={app.selectedJoint === j.k}>
            <button class="jname" onclick={() => (app.selectedJoint = j.k)}>{word(j.n)}</button>
            <input type="range" min={lo(j.k)} max={hi(j.k)} step="1" value={rel(j.k)}
                   aria-label="{word(j.n)} in degrees"
                   onfocus={() => (app.selectedJoint = j.k)}
                   onpointerdown={() => setJoint(j.k, app.posing![j.k])}
                   oninput={e => setJoint(j.k, r.home[j.k] + +(e.currentTarget as HTMLInputElement).value / DEG, false)} />
            <input type="number" class="num" min={lo(j.k)} max={hi(j.k)} value={rel(j.k)}
                   aria-label="{word(j.n)} degrees"
                   onchange={e => setJoint(j.k, r.home[j.k] + +(e.currentTarget as HTMLInputElement).value / DEG)} />
          </div>
        {/each}
      </div>
    {/each}

    <div class="actions">
      <button class="btn primary" onclick={keep}>{editingId ? 'Save changes' : 'Keep it as a pose'}</button>
      <button class="btn plain" onclick={finish}>Cancel</button>
    </div>
    <p class="small muted pad">Drag a handle on the duck: up raises the angle, Shift for fine steps. Posing holds the world still; Motions plays it for real.</p>
  {:else}
    <div class="actions top">
      <button class="btn primary" onclick={() => begin()}><Icon name="plus" /> New pose</button>
      <button class="btn plain" onclick={() => fileInput?.click()}><Icon name="upload" /> Open .duckpose</button>
      <input bind:this={fileInput} type="file" accept=".duckpose,application/json" multiple hidden
             onchange={e => importFiles((e.currentTarget as HTMLInputElement).files)} />
    </div>

    <h2 class="section-title">My poses</h2>
    {#if app.poses.length}
      <div class="group card list">
        {#each app.poses as p (p.id)}
          <div class="row">
            <span class="txt">
              <strong>{p.name}</strong>
              {#if p.about}<span class="small secondary">{p.about}</span>{/if}
              <span class="small muted">{summary(r, fromFile(r, p))}</span>
            </span>
            <span class="row-tools">
              <button class="btn small plain icon" title="Edit" aria-label="Edit {p.name}" onclick={() => begin(p)}><Icon name="pencil" /></button>
              <button class="btn small plain icon" title="Keep a mirrored copy" aria-label="Mirror {p.name}" onclick={() => mirrorCopy(p)}><Icon name="mirror" /></button>
              <button class="btn small plain icon" title="Save as a .duckpose file" aria-label="Export {p.name}" onclick={() => download(`${p.name}.duckpose`, p).then(t => t && say(t))}><Icon name="download" /></button>
              <button class="btn small plain icon" title="Delete" aria-label="Delete {p.name}" onclick={() => remove(p)}><Icon name="trash" /></button>
            </span>
          </div>
        {/each}
      </div>
      <div class="actions">
        <button class="btn small teal" onclick={() => go('studio', 'motions')}><Icon name="film" /> Make a motion from these</button>
        <button class="btn small plain" onclick={exportAll}><Icon name="download" /> Export all</button>
      </div>
    {:else}
      <div class="card empty">
        <p>No poses yet. Press New pose, drag the duck's joints into shape, and keep it by name. A pose made on the iPhone opens here too.</p>
      </div>
    {/if}
  {/if}
</div>

<style>
  .body { flex: 1; padding: 0 16px 24px; }
  .pad { padding: 12px 4px; }
  .editor { padding: 14px; display: flex; flex-direction: column; gap: 12px; }
  .sum { min-height: 1.4em; }
  .tools, .actions { display: flex; flex-wrap: wrap; gap: 8px; }
  .actions { margin-top: 16px; }
  .actions.top { margin-top: 4px; }
  .joints { padding: 6px 12px; }
  .joint { display: grid; grid-template-columns: 112px 1fr 64px; align-items: center; gap: 10px; padding: 5px 0; }
  .joint.on .jname { color: var(--action-ink); }
  .jname { border: 0; background: none; text-align: left; padding: 0; cursor: pointer; font-weight: 800; font-size: 14px; color: var(--text-primary); }
  .num { min-height: 32px !important; padding: 4px 8px !important; width: 64px; text-align: right; }
  .list { overflow: hidden; }
  .row { display: flex; align-items: center; gap: 10px; padding: 10px 12px; border-bottom: 1px solid var(--separator); }
  .row:last-child { border-bottom: 0; }
  .txt { display: flex; flex-direction: column; gap: 2px; flex: 1; min-width: 0; }
  .txt strong { font-family: var(--font-rounded); font-weight: 900; }
  .row-tools { display: flex; gap: 4px; flex: none; }
  .row-tools .btn { width: 32px; box-shadow: none; border-width: 1.5px; }
  .empty { padding: 16px; }
</style>
