<script lang="ts">
  // Draft with words. The prompt, the parser and the closed joint vocabulary are
  // duckbench's chat.mjs (vendored, pinned), which is itself a port of the
  // iPhone's ChatDraft/MotionProposal: the model picks saved pose NAMES and
  // joint WORDS from a closed list and never writes raw angles.
  import { onMount, tick } from 'svelte';
  import Icon from './Icon.svelte';
  import { app, getStage, persistMotions, persistPoses, say, startPosing, stopPosing } from './app.svelte';
  import { fromFile, summary, toFile, uniqueName, type Keyframe } from './poses';

  /* eslint-disable @typescript-eslint/no-explicit-any */
  let chat: any = $state(null);
  onMount(async () => { chat = await import(/* @vite-ignore */ new URL('./bench/chat.mjs', document.baseURI).href); });

  const STORE = 'studio.chat.v1';
  const saved = (() => { try { return JSON.parse(localStorage.getItem(STORE) || '{}'); } catch { return {}; } })();
  let provider = $state<string>(saved.provider || 'ollama');
  let model = $state<string>(saved.model || '');
  let url = $state<string>(saved.url || '');
  let key = $state<string>(saved.key || '');
  let remember = $state<boolean>(!!saved.remember);
  let input = $state('');
  let busy = $state(false);
  let setup = $state(!saved.provider);
  type Msg = { who: 'you' | 'duck'; text: string; motion?: { name: string; frames: Keyframe[]; poses: string[] }; pose?: any };
  let log = $state<Msg[]>([]);
  let history: { role: string; content: string }[] = [];
  let logEl: HTMLOListElement;

  function persist() {
    try { localStorage.setItem(STORE, JSON.stringify({ provider, model, url, key: remember ? key : '', remember })); } catch { /* */ }
  }
  const p = $derived(chat?.PROVIDERS?.[provider]);
  const robot = () => ({ names: app.robot!.names, home: app.robot!.home, lo: app.robot!.lo, hi: app.robot!.hi });

  async function send() {
    const text = input.trim();
    if (!text || !chat || !app.robot || busy) return;
    input = '';
    log.push({ who: 'you', text });
    persist();
    busy = true;
    history.push({ role: 'user', content: text });
    history = history.slice(-8);
    await scroll();
    try {
      const r = app.robot;
      const system = chat.instructions(robot(), app.poses, (x: any) => summary(r, fromFile(r, x)));
      const reply = await chat.ask({ provider, model, url, key }, system, history);
      history.push({ role: 'assistant', content: reply });
      show(chat.parse(reply));
    } catch (err) {
      history.pop();
      log.push({ who: 'duck', text: (err as Error).message });
    } finally { busy = false; await scroll(); }
  }

  function show(proposal: any) {
    const r = app.robot!;
    const ff = (x: any) => fromFile(r, x);
    if (proposal.kind === 'pose') {
      const d = chat.resolvePose(proposal, app.poses, robot(), ff);
      const extra = d.beak ? ' The practice duck has no beak motor, so the beak was left out.' : '';
      log.push({ who: 'duck', text: `A pose, "${d.name}": ${summary(r, d.q)}.${d.from ? ` Starts from "${d.from}".` : ''}${extra}`, pose: d });
      return;
    }
    const m = chat.resolveMotion(proposal, app.poses, robot(), ff);
    const endT = m.frames[m.frames.length - 1].t;
    const uses = m.poses.length ? ` Uses your poses: ${m.poses.join(', ')}.` : '';
    const extra = m.beak ? ' The practice duck has no beak motor, so the beak was left out.' : '';
    log.push({ who: 'duck', text: `A motion, "${m.name}": ${m.frames.length} keyframes over ${endT.toFixed(1)} s.${uses}${extra}`, motion: m });
  }

  async function run(m: Msg['motion']) {
    const s = getStage(); if (!s || !m) return;
    if (app.posing) stopPosing();
    const ok = await s.play(m.frames, 1);
    say(ok ? `Playing "${m.name}". It rides the standing policy, so deep leg moves come out shallower.` : 'The duck is busy. Try again when it has finished.');
  }
  function keepMotion(m: Msg['motion']) {
    if (!m) return;
    app.motions.unshift({ id: crypto.randomUUID(), name: m.name, poses: [], move: 0, hold: 0, frames: m.frames, madeAt: Date.now() / 1000 });
    persistMotions(); say(`Kept "${m.name}". It is in Moves now.`);
  }
  function keepPose(d: any) {
    const r = app.robot!;
    const n = uniqueName(app.poses, d.name);
    app.poses.unshift(toFile(r, n, d.about, d.q, { kind: 'derived', how: 'drafted in the chat' }));
    persistPoses(); say(`Kept as the pose "${n}".`);
  }
  async function scroll() { await tick(); logEl?.lastElementChild?.scrollIntoView({ block: 'nearest' }); }
  const origin = typeof location !== 'undefined' ? location.origin : '*';
</script>

<div class="wrap">
  <div class="setup card">
    <button class="sethead" onclick={() => (setup = !setup)} aria-expanded={setup}>
      <span><strong>Where the chat runs</strong> <span class="small secondary">· {p?.label ?? '…'}</span></span>
      <span class="turn" class:open={setup}><Icon name="chevron" size={16} /></span>
    </button>
    {#if setup && chat}
      <div class="fields">
        <label class="field"><span>Model service</span>
          <select bind:value={provider} onchange={persist}>
            {#each Object.entries(chat.PROVIDERS) as [id, v]}<option value={id}>{(v as any).label}</option>{/each}
          </select></label>
        <div class="two">
          <label class="field"><span>Model</span><input type="text" bind:value={model} placeholder={p?.model} /></label>
          <label class="field"><span>Address</span><input type="text" bind:value={url} placeholder={p?.url} /></label>
        </div>
        {#if p?.key}
          <label class="field"><span>API key</span><input type="password" bind:value={key} autocomplete="off" /></label>
          <label class="check"><input type="checkbox" bind:checked={remember} onchange={persist} /> Remember the key on this computer</label>
          <p class="small muted">The key goes from this app straight to the provider. Nothing else sees it.</p>
        {:else}
          <p class="small muted">Runs on your own computer. Start Ollama with <code>OLLAMA_ORIGINS={origin}</code> so this app may talk to it.</p>
        {/if}
      </div>
    {/if}
  </div>

  <ol class="log scroll" bind:this={logEl} aria-live="polite">
    {#if !log.length}
      <li class="hint">
        <p class="secondary">Ask for a motion or a pose, in plain words. It can use your saved poses by name{app.poses.length ? `, like "${app.poses[0].name}"` : ''}.</p>
        <p class="small muted">Try: "nod twice, then look left" · "keep a pose with the head tilted, for listening"</p>
      </li>
    {/if}
    {#each log as m}
      <li class={m.who}>
        <p>{m.text}</p>
        {#if m.motion}
          <div class="acts">
            <button class="btn small primary" onclick={() => run(m.motion)}><Icon name="play" /> Run it</button>
            <button class="btn small yellow" onclick={() => keepMotion(m.motion)}>Keep it</button>
          </div>
        {/if}
        {#if m.pose}
          <div class="acts">
            <button class="btn small primary" onclick={() => keepPose(m.pose)}>Keep it as a pose</button>
            <button class="btn small plain" onclick={() => startPosing(m.pose.q)}>Show me</button>
          </div>
        {/if}
      </li>
    {/each}
    {#if busy}<li class="duck"><p class="muted">Thinking…</p></li>{/if}
  </ol>

  <form class="composer" onsubmit={e => { e.preventDefault(); send(); }}>
    <textarea bind:value={input} rows="2" placeholder="Wave hello with the head, then bow"
              onkeydown={e => { if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); send(); } }}></textarea>
    <button class="btn primary icon" type="submit" disabled={busy || !input.trim()} aria-label="Send"><Icon name="send" /></button>
  </form>
</div>

<style>
  .wrap { flex: 1; min-height: 0; display: flex; flex-direction: column; gap: 10px; padding: 0 16px 16px; }
  .setup { padding: 4px 4px; }
  .sethead { width: 100%; display: flex; justify-content: space-between; align-items: center; padding: 10px 12px;
    border: 0; background: none; cursor: pointer; color: var(--text-primary); text-align: left; }
  .sethead strong { font-family: var(--font-rounded); font-weight: 900; }
  .turn { display: grid; transition: transform 120ms; }
  .turn.open { transform: rotate(90deg); }
  .fields { display: flex; flex-direction: column; gap: 10px; padding: 4px 12px 12px; }
  .two { display: grid; grid-template-columns: 1fr 1fr; gap: 10px; }
  .check { display: flex; gap: 8px; align-items: center; font-size: 14px; }
  code { font-size: 12px; background: var(--surface-interactive); padding: 1px 4px; border-radius: 4px; }
  .log { flex: 1; min-height: 0; list-style: none; margin: 0; padding: 4px 2px; display: flex; flex-direction: column; gap: 10px; }
  .log li { max-width: 92%; padding: 10px 14px; border-radius: 18px; display: flex; flex-direction: column; gap: 8px; }
  .log li.you { align-self: flex-end; background: var(--action-teal); color: var(--on-fill); border: var(--edge); border-bottom-right-radius: 6px; }
  .log li.duck { align-self: flex-start; background: var(--surface-elevated); border: 1px solid var(--separator); border-bottom-left-radius: 6px; }
  .log li.hint { max-width: 100%; padding: 8px 4px; gap: 6px; }
  .acts { display: flex; gap: 6px; flex-wrap: wrap; }
  .composer { display: flex; gap: 8px; align-items: flex-end; }
  .composer textarea { flex: 1; min-height: 48px; }
</style>
