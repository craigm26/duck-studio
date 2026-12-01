<script lang="ts">
  // A small, closed set of line icons (24px grid, 2px stroke), standing in for
  // the SF Symbols the iPhone app uses. Named after those symbols.
  let { name, size = 20 }: { name: string; size?: number } = $props();
  const P: Record<string, string> = {
    gamecontroller: 'M6 9h4M8 7v4M15 10h.01M18 8h.01M7.5 5h9a4.5 4.5 0 0 1 4.4 3.6l1 5A3 3 0 0 1 17 16.4L15.5 15h-7L7 16.4A3 3 0 0 1 2.1 13.6l1-5A4.5 4.5 0 0 1 7.5 5z',
    grid: 'M4 4h7v7H4zM13 4h7v7h-7zM4 13h7v7H4zM13 13h7v7h-7z',
    wand: 'M15 4V2M15 10V8M11 6h2M17 6h2M4 20 14.5 9.5M17.8 2.8l.7.7M4 4l1 1M19 13l1 1',
    figure: 'M12 5.5a1.5 1.5 0 1 0 0-3 1.5 1.5 0 0 0 0 3zM6 9l6-1 6 1M12 8v6M9 21l3-7 3 7',
    film: 'M4 4h16v16H4zM8 4v16M16 4v16M4 9h4M4 15h4M16 9h4M16 15h4',
    bubble: 'M21 12a8 8 0 0 1-11.6 7.1L4 20l1.1-4.4A8 8 0 1 1 21 12z',
    gear: 'M12 15a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z',
    chevron: 'M9 6l6 6-6 6',
    back: 'M15 6l-6 6 6 6',
    play: 'M7 4.5v15l12-7.5z',
    stop: 'M7 7h10v10H7z',
    reset: 'M3 12a9 9 0 1 0 3-6.7L3 8M3 3v5h5',
    plus: 'M12 5v14M5 12h14',
    mirror: 'M12 3v18M8 7l-5 5 5 5M16 7l5 5-5 5',
    undo: 'M9 14 4 9l5-5M4 9h10.5a5.5 5.5 0 0 1 0 11H11',
    redo: 'M15 14l5-5-5-5M20 9H9.5a5.5 5.5 0 0 0 0 11H13',
    trash: 'M4 7h16M10 11v6M14 11v6M5 7l1 13h12l1-13M9 7V4h6v3',
    download: 'M12 4v11M7 10l5 5 5-5M5 20h14',
    upload: 'M12 20V9M7 14l5-5 5 5M5 4h14',
    pencil: 'M4 20h4L19 9l-4-4L4 16zM13.5 6.5l4 4',
    send: 'M4 12 20 4l-6 16-3-7z',
    sparkles: 'M12 3l1.8 4.7L18.5 9.5l-4.7 1.8L12 16l-1.8-4.7L5.5 9.5l4.7-1.8zM19 15l.8 2.2L22 18l-2.2.8L19 21l-.8-2.2L16 18l2.2-.8z',
    skate: 'M5 15h13a2 2 0 0 0 2-2V8M5 15a2 2 0 0 1-2-2V7M7 19a1.5 1.5 0 1 0 0-.01M17 19a1.5 1.5 0 1 0 0-.01',
    keyboard: 'M3 6h18v12H3zM7 10h.01M11 10h.01M15 10h.01M7 14h10',
    sun: 'M12 16a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.3-1.3M17.7 6.3l1.4-1.4',
    info: 'M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 11v6M12 7.5h.01',
  };
</script>

<svg viewBox="0 0 24 24" width={size} height={size} fill="none" stroke="currentColor"
     stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
  <path d={P[name] ?? P.info} />
</svg>
