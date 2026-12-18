'use strict';
const paths={
  grid:'<rect x="3" y="3" width="7" height="7" rx="1.6"/><rect x="14" y="3" width="7" height="7" rx="1.6"/><rect x="3" y="14" width="7" height="7" rx="1.6"/><rect x="14" y="14" width="7" height="7" rx="1.6"/>',
  video:'<rect x="2.5" y="5" width="14" height="14" rx="3"/><path d="m16.5 10 4.8-3v10l-4.8-3"/>',
  image:'<rect x="3" y="3" width="18" height="18" rx="3"/><path d="m3 17 5-5 4 4 5-6 4 4"/><circle cx="8.5" cy="8" r="1.5"/>',
  audio:'M9 18V5l12-2v13M9 9l12-2M9 18c0 3.8-7 4.5-7 .6S9 14.3 9 18Zm12-2c0 3.8-7 4.5-7 .6s7-4.3 7-.6Z',
  jobs:'<path d="M3.5 5v5h5M3.5 10a9 9 0 1 1 .8 6M12 7.3V12l3.3 2"/>',
  folder:'M3 9V6a2 2 0 0 1 2-2h5l2.5 3h6A2.5 2.5 0 0 1 21 9.5M4 20l-1.9-8.5A1.3 1.3 0 0 1 3.4 10h17.2a1.3 1.3 0 0 1 1.3 1.5L20 20Z',
  phone:'<rect x="6" y="2" width="12" height="20" rx="2.4"/><path d="M11 18.5h2"/>',
  desktop:'<rect x="2" y="3" width="20" height="14" rx="2"/><path d="M12 17v4m-4 0h8"/>',
  search:'<circle cx="10.3" cy="10.3" r="6.8"/><path d="m15.5 15.5 5 5"/>',
  more:'<circle cx="12" cy="12" r="9"/><path d="M9.5 9a2.5 2.5 0 1 1 4.1 1.9c-1.1.8-1.6 1.1-1.6 2.5M12 16.5h.01"/>',
  privacy:'<path d="M12 2c4 3 8.5 3.5 8.5 3.5v6c0 5.5-5 9-8.5 10.5-3.5-1.5-8.5-5-8.5-10.5v-6S8 5 12 2Z"/><path d="m8.3 11.6 2.5 2.5 5-5.3"/>',
  convert:'M2.5 14V6.5A2.5 2.5 0 0 1 5 4h10a2.5 2.5 0 0 1 2.5 2.5V9M3 14l4.5-4.5 3.5 3.4M7.5 14H5a2.5 2.5 0 0 1-2.5-2.5M12 13h10l-2.6-2.6M21 18H10l2.6 2.6M12.4 7.8h.2',
  shrink:'M3 8V5a2 2 0 0 1 2-2h3m8 0h3a2 2 0 0 1 2 2v3m0 8v3a2 2 0 0 1-2 2h-3m-8 0H5a2 2 0 0 1-2-2v-3M6 6l4 4m-4 0h4V6m8 12-4-4m4 0h-4v4',
  stitch:'<rect x="4" y="2.6" width="16" height="7.3" rx="1.8"/><rect x="4" y="14.1" width="16" height="7.3" rx="1.8"/><path d="m7.5 9.7 4.2-4 4.2 4m-6 11.5 4-4.5 4 4.5"/>',
  reverse:'<path d="M3 5v5h5M3.3 10a9 9 0 1 1 .8 6"/><path d="m10.5 8.5 5.2 3.6-5.2 3.3Z" fill="currentColor" stroke-width="1.2"/>',
  gif:'<rect x="1" y="4" rx="3" width="22" height="16"/><path d="M8.7 10c-.6-2.5-4.7-2.2-4.7 1v2c0 3 4.9 3.5 4.9.2v-1H7m5-3.5v6.6m3.2 0V8.7h4.7m-4.5 3.5h3.4" stroke-width="1.65"/>',
  extract:'M3 9v6m4-10v14m4-12v10m4-6v2m4-5v8m3-5v2',
  rotate:'<rect x="6.3" y="6.3" width="11.4" height="11.4" rx="2" transform="rotate(-23 12 12)"/><path d="M3 9A9.5 9.5 0 0 1 18 4M18 1v4h-4m7 10a9.5 9.5 0 0 1-15 5m0 3v-4h4"/>',
  speed:'<path d="M3.5 18a10 10 0 1 1 17 0H3.5ZM12 14.4l5-6M6.2 12H6m2.2-3.7L8 8.1M12 7v-.4"/><circle cx="12" cy="14.5" r="1.1"/>',
  videozip:'<rect x="2" y="4.5" width="20" height="15" rx="2.4"/><path d="M5 4.5v15m14-15v15M2 9h3m-3 6h3m14-6h3m-3 6h3m-12-6.5 4.8 3.4L10 15Z"/>',
  sound:'M3 10v4m4-8v12m5-15v18m5-15v12m4-8v4',
  trim:'<circle cx="6" cy="6" r="3.3"/><circle cx="6" cy="18" r="3.3"/><path d="m8.5 8 12 12M8.4 16 20.5 4"/>',
  live:'<circle cx="12" cy="12" r="10" stroke-dasharray=".6 2.55"/><circle cx="12" cy="12" r="6.7"/><circle cx="12" cy="12" r="3.4"/>',
  next:'m9 5 7 7-7 7',go:'M4 12h16m-6-6 6 6-6 6', back:'M20 12H4m6 6-6-6 6-6',
  up:'m5 15 7-7 7 7',down:'m5 9 7 7 7-7',close:'M6 6l12 12M6 18 18 6',
  plus:'M12 5v14M5 12h14',add:'M12 16V3m-5 5 5-5 5 5M3 15v4q0 2 2 2h14q2 0 2-2v-4',
  download:'M12 3v13m-5-5 5 5 5-5M3 16v3q0 2 2 2h14q2 0 2-2v-3',
  check:'m4 12 5.4 5.4L20 6.5',
  adjust:'<path d="M4 7h3m5 0h8M4 17h8m5 0h3"/><circle cx="9.5" cy="7" r="2.5"/><circle cx="14.5" cy="17" r="2.5"/>',
  play:'M6 4v16l14-8Z',pause:'M8 4v16M16 4v16',menu:'M4 6h16M4 12h16M4 18h16',spark:'m12 3 2.5 6.5L21 12l-6.5 2.5L12 21l-2.5-6.5L3 12l6.5-2.5Z',
  browser:'<rect x="2" y="3.5" width="20" height="17" rx="2.5"/><path d="M2 9h20M6 6.3h.1m3 0h.1"/>',
  clip:'<path d="M8 5H5a2 2 0 0 0-2 2v13a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-3"/><rect x="8" y="2" rx="2" width="13" height="14"/>',
};
function icon(name,s=21){
 let body=paths[name]||paths.grid;
 return '<svg class="icon" aria-hidden="true" width="'+s+'" height="'+s+'" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">'+(body.startsWith('<')?body:'<path d="'+body+'"/>')+'</svg>';
}
