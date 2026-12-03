<script lang="ts">
  // The play modes over the stage: the caption box, the mode list, Confirm and
  // Clear, and the Talk box. The rules and every caption come from duckbench's
  // pinned playmodes.js (see play.svelte.ts); this only draws them.
  import { app } from './app.svelte';
  import { motionTrack } from './poses';
  import {
    play, bootPlay, modeHint, setMode, confirm, clear, dropBall, planMotion,
    hear, setLevel, setUseModel, listenOnce,
  } from './play.svelte';

  let { canvas }: { canvas: HTMLCanvasElement } = $props();

  $effect(() => {
    if (canvas && app.status.activity !== 'loading' && app.status.activity !== 'error') void bootPlay(canvas);
  });

  let open = $state(true);
  let earlier = $state(false);
  let said = $state('');
  let motionId = $state('');
  let askModel = $state(false);

  const latest = $derived(play.captions.length ? play.captions[play.captions.length - 1] : 'The duck is standing.');
  const hint = $derived(play.mode === 'drive'
    ? 'Pick a mode, then click the floor in the picture. Off means you drive as usual.'
    : modeHint(play.mode));

  function sayIt() { const t = said; said = ''; if (t.trim()) hear(t); }
  function ghostMotion() {
    const m = app.motions.find(x => x.id === motionId);
    if (!m || !app.robot) return;
    planMotion(m.frames ?? motionTrack(app.robot, app.poses, m.poses, m.move, m.hold), m.name);
  }
</script>

<div class="play" aria-label="Play modes">
  <div class="caption" role="status" aria-live="polite">
    <p class="now">{latest}</p>
    {#if play.reacting}
      <p class="count">Reacting in {play.reacting.left} s</p>
    {/if}
    {#if play.captions.length > 1}
      <button class="earlier-btn" onclick={() => (earlier = !earlier)} aria-expanded={earlier}>
        {earlier ? 'Hide earlier lines' : 'Earlier lines'}
      </button>
      {#if earlier}
        <ol class="log">
          {#each play.captions.slice(-9, -1).reverse() as line}<li>{line}</li>{/each}
        </ol>
      {/if}
    {/if}
  </div>

  <div class="card box">
    <div class="row">
      <label class="small strong" for="playMode">Mode</label>
      <select id="playMode" value={play.mode} disabled={!play.ready}
              onchange={e => setMode((e.currentTarget as HTMLSelectElement).value)}>
        <option value="drive">Off: just drive</option>
        {#each play.modes as m}<option value={m.id}>{m.label}</option>{/each}
      </select>
      <button class="btn small plain" onclick={() => (open = !open)} aria-expanded={open}>
        {open ? 'Less' : 'More'}
      </button>
    </div>

    {#if open}
      <p class="small muted hint">{hint}</p>

      <div class="row buttons">
        {#if play.confirm}
          <button class="btn small primary" onclick={confirm}>{play.confirm}</button>
        {/if}
        {#if play.mode === 'ball'}
          <button class="btn small yellow" onclick={dropBall}>Drop in front of the left foot</button>
        {/if}
        {#if play.mode !== 'drive' && play.mode !== 'help' && play.mode !== 'talk'}
          <button class="btn small plain" onclick={clear}>Clear</button>
        {/if}
      </div>

      {#if play.mode === 'plan'}
        <div class="row">
          <select bind:value={motionId} aria-label="A saved motion to ghost">
            <option value="">A saved motion…</option>
            {#each app.motions as m}<option value={m.id}>{m.name}</option>{/each}
          </select>
          <button class="btn small plain" onclick={ghostMotion} disabled={!motionId}>Ghost it</button>
        </div>
        <div class="real">
          <button class="btn small plain" disabled aria-describedby="realWhy">Send to a real duck</button>
          <p class="small muted" id="realWhy">Not yet. These modes drive the practice duck only; this app cannot send a plan to a real duck.</p>
        </div>
      {/if}

      {#if play.mode === 'talk'}
        <div class="talk">
          <div class="row">
            <input type="text" bind:value={said} placeholder="Say something to the duck"
                   aria-label="A sentence for the duck" onkeydown={e => { if (e.key === 'Enter') { e.preventDefault(); sayIt(); } }} />
            <button class="btn small primary" onclick={sayIt} disabled={!said.trim()}>Say</button>
            {#if play.canListen}
              <button class="btn small teal" onclick={listenOnce} disabled={play.listening}>
                {play.listening ? 'Listening' : 'Listen'}
              </button>
            {/if}
          </div>
          {#if !play.canListen}
            <p class="small muted">No speech recognition here. Type, or use the example sentences.</p>
          {/if}
          <div class="chips">
            {#each play.examples as ex}<button class="btn small plain" onclick={() => hear(ex)}>{ex}</button>{/each}
          </div>
          <div class="row">
            <label class="small strong" for="talkLevel">Reacts</label>
            <select id="talkLevel" value={play.level} onchange={e => setLevel((e.currentTarget as HTMLSelectElement).value)}>
              {#each play.levels as l}<option value={l.id}>{l.words}</option>{/each}
            </select>
          </div>
          <label class="small check">
            <input type="checkbox" bind:checked={askModel} onchange={() => setUseModel(askModel)} />
            When the phrase table is unsure, also ask the chat model set up under Studio, Chat. Off unless you tick it; nothing is sent otherwise.
          </label>
          <p class="small muted">A clear feeling gets a head pose after a 3 second countdown; Cancel stops it. A plain sentence gets nothing. Your own saved pose named hello, happy, excited, curious or sad is used first.{play.canListen ? ' Listening uses the browser’s speech recognition, which can send your voice to the browser maker.' : ''}</p>
        </div>
      {/if}
    {/if}
  </div>
</div>

<style>
  .play {
    position: absolute; top: 82px; left: 14px; width: min(500px, calc(100% - 28px));
    display: flex; flex-direction: column; gap: 8px; pointer-events: none;
  }
  .play > * { pointer-events: auto; }
  /* THE CAPTIONS. Large white words on black, whatever the stage colours are:
     this is how someone who cannot hear the duck knows what it is doing. */
  .caption {
    background: #000; color: #fff; border-radius: var(--radius-control);
    padding: 10px 14px; box-shadow: var(--shadow-soft);
  }
  .now { margin: 0; font-size: 20px; font-weight: 800; line-height: 1.3; }
  .count { margin: 4px 0 0; font-size: 18px; font-weight: 800; color: #ffd24a; }
  .earlier-btn {
    margin-top: 6px; background: none; border: 1px solid #fff6; color: #fff; border-radius: 8px;
    padding: 2px 8px; font-size: 13px; cursor: pointer;
  }
  .log { margin: 6px 0 0; padding-left: 18px; font-size: 15px; line-height: 1.35; color: #e8e8e8; max-height: 180px; overflow: auto; }
  .box { padding: 10px 12px; display: flex; flex-direction: column; gap: 8px; }
  .row { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; }
  .row select, .row input[type="text"] { flex: 1; min-width: 0; }
  .buttons:empty { display: none; }
  .hint { margin: 0; }
  .strong { font-weight: 800; }
  .real p { margin: 4px 0 0; }
  .talk { display: flex; flex-direction: column; gap: 8px; }
  .talk p { margin: 0; }
  .chips { display: flex; flex-wrap: wrap; gap: 6px; }
  .check { display: flex; gap: 8px; align-items: flex-start; }
</style>
