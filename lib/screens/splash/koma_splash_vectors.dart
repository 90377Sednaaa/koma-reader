/// Raw SVG vector assets for Koma's animated splash screen.
/// Extracted from official vector asset `koma-animated-splashscreen.svg` (viewBox: 0 0 390 844).
library;

/// Top-left sweeping crescent moon arc with charcoal-to-black gradient.
const String moonArcTopLeftSvg = '''
<svg viewBox="0 0 390 844" width="390" height="844" xmlns="http://www.w3.org/2000/svg">
  <defs>
    <linearGradient id="grad-arc-tl" x1="85%" y1="0%" x2="0%" y2="100%">
      <stop offset="0%" stop-color="#222222"/>
      <stop offset="55%" stop-color="#191919"/>
      <stop offset="100%" stop-color="#0d0d0d"/>
    </linearGradient>
  </defs>
  <path d="M 145,0 L 178,0 C 164,132 106,274 0,348 C 92,265 136,130 145,0 Z" fill="url(#grad-arc-tl)"/>
</svg>
''';

/// Bottom-right sweeping crescent moon arc with black-to-charcoal gradient.
const String moonArcBottomRightSvg = '''
<svg viewBox="0 0 390 844" width="390" height="844" xmlns="http://www.w3.org/2000/svg">
  <defs>
    <linearGradient id="grad-arc-br" x1="100%" y1="0%" x2="15%" y2="100%">
      <stop offset="0%" stop-color="#0e0e0e"/>
      <stop offset="45%" stop-color="#1a1a1a"/>
      <stop offset="100%" stop-color="#222222"/>
    </linearGradient>
  </defs>
  <path d="M 390,636 C 296,695 236,762 216,844 L 184,844 C 210,750 282,682 390,636 Z" fill="url(#grad-arc-br)"/>
</svg>
''';

/// Top-right stylized traditional Japanese cloud silhouette.
const String cloudTopRightSvg = '''
<svg viewBox="0 0 390 844" width="390" height="844" xmlns="http://www.w3.org/2000/svg">
  <defs>
    <linearGradient id="grad-cloud-tr" x1="0%" y1="50%" x2="100%" y2="50%">
      <stop offset="0%" stop-color="#272727"/>
      <stop offset="55%" stop-color="#191919"/>
      <stop offset="100%" stop-color="#070707"/>
    </linearGradient>
  </defs>
  <path d="M 286,68 H 396 V 88 H 360 A 7.5,7.5 0 0 0 360,103 H 396 V 148 H 315 A 10,10 0 0 1 305,138 A 10,10 0 0 1 315,128 H 313 A 7.5,7.5 0 0 0 313,113 H 240 A 11,11 0 0 1 229,102 A 11,11 0 0 1 240,91 H 328 A 6.5,6.5 0 0 0 328,78 H 286 A 5,5 0 0 1 281,73 A 5,5 0 0 1 286,68 Z" fill="url(#grad-cloud-tr)"/>
</svg>
''';

/// Bottom-left stylized traditional Japanese cloud silhouette.
const String cloudBottomLeftSvg = '''
<svg viewBox="0 0 390 844" width="390" height="844" xmlns="http://www.w3.org/2000/svg">
  <defs>
    <linearGradient id="grad-cloud-bl" x1="0%" y1="50%" x2="100%" y2="50%">
      <stop offset="0%" stop-color="#070707"/>
      <stop offset="45%" stop-color="#191919"/>
      <stop offset="100%" stop-color="#272727"/>
    </linearGradient>
  </defs>
  <path d="M -6,711 H 78 A 10.5,10.5 0 0 1 88.5,721.5 A 10.5,10.5 0 0 1 78,732 H 37 A 6.5,6.5 0 0 0 37,745 H 143 A 10.5,10.5 0 0 1 153.5,755.5 A 10.5,10.5 0 0 1 143,766 H 65 A 6.5,6.5 0 0 0 65,779 H 84 A 9.5,9.5 0 0 1 93.5,788.5 A 9.5,9.5 0 0 1 84,798 H -6 V 776 H 35 A 7,7 0 0 0 35,762 H -6 Z" fill="url(#grad-cloud-bl)"/>
</svg>
''';

/// Centerpiece: Katakana "コマ" glyphs and "— K O M A —" subtitle.
const String komaCenterpieceSvg = '''
<svg viewBox="0 0 390 844" width="390" height="844" xmlns="http://www.w3.org/2000/svg">
  <defs>
    <linearGradient id="grad-koma-logo" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="#ffffff"/>
      <stop offset="48%" stop-color="#ffffff"/>
      <stop offset="52%" stop-color="#f3f3f3"/>
      <stop offset="100%" stop-color="#ffffff"/>
    </linearGradient>
    <linearGradient id="grad-line-left" x1="0%" y1="50%" x2="100%" y2="50%">
      <stop offset="0%" stop-color="#ffffff" stop-opacity="0.15"/>
      <stop offset="100%" stop-color="#ffffff" stop-opacity="0.95"/>
    </linearGradient>
    <linearGradient id="grad-line-right" x1="0%" y1="50%" x2="100%" y2="50%">
      <stop offset="0%" stop-color="#ffffff" stop-opacity="0.95"/>
      <stop offset="100%" stop-color="#ffffff" stop-opacity="0.15"/>
    </linearGradient>
  </defs>

  <!-- Katakana "コ" -->
  <path d="M 118,352 H 171 A 18,18 0 0 1 189,370 V 409 A 18,18 0 0 1 171,427 H 120 A 10.5,10.5 0 0 1 109.5,416.5 A 10.5,10.5 0 0 1 120,406 H 162 A 6,6 0 0 0 168,400 V 379 A 6,6 0 0 0 162,373 H 118 A 10.5,10.5 0 0 1 107.5,362.5 A 10.5,10.5 0 0 1 118,352 Z" fill="url(#grad-koma-logo)"/>
  
  <!-- Subtle diagonal gloss sheen across "コ" -->
  <path d="M 156,352 L 189,352 L 189,388 L 135,427 L 116,427 Z" fill="#ffffff" fill-opacity="0.04"/>

  <!-- Katakana "マ" -->
  <path d="M 207,352 H 273 C 284.5,352 289.5,365 281.5,374 L 251.5,407.5 L 260,416 A 10.2,10.2 0 0 1 260,430.5 A 10.2,10.2 0 0 1 245.5,430.5 L 213.5,398.5 A 10.2,10.2 0 0 1 213.5,384 A 10.2,10.2 0 0 1 228,384 L 237,393 L 255,373 H 207 A 10.5,10.5 0 0 1 196.5,362.5 A 10.5,10.5 0 0 1 207,352 Z" fill="url(#grad-koma-logo)"/>

  <!-- Subtitle: "— K O M A —" -->
  <g transform="translate(0, 487)">
    <!-- Left Tapered Line -->
    <path d="M 104,0.6 L 134,0 L 134,1.6 L 104,1.0 Z" fill="url(#grad-line-left)"/>

    <!-- Geometric "K O M A" Letters -->
    <g fill="#ffffff" transform="translate(156.5, -5.5)">
      <!-- K -->
      <path d="M 0,0 H 1.8 V 5.4 L 6.8,0 H 9.1 L 4.7,4.7 L 9.4,11.5 H 7.2 L 3.4,5.9 L 1.8,7.6 V 11.5 H 0 V 0 Z"/>
      <!-- O -->
      <path d="M 25.8,-0.2 C 29.1,-0.2 31.4,2.2 31.4,5.75 C 31.4,9.3 29.1,11.7 25.8,11.7 C 22.5,11.7 20.2,9.3 20.2,5.75 C 20.2,2.2 22.5,-0.2 25.8,-0.2 Z M 25.8,1.4 C 23.5,1.4 22.0,3.2 22.0,5.75 C 22.0,8.3 23.5,10.1 25.8,10.1 C 28.1,10.1 29.6,8.3 29.6,5.75 C 29.6,3.2 28.1,1.4 25.8,1.4 Z"/>
      <!-- M -->
      <path d="M 44.5,0 H 46.8 L 50.4,8.8 L 54.0,0 H 56.3 V 11.5 H 54.6 V 3.1 L 51.1,11.5 H 49.7 L 46.2,3.1 V 11.5 H 44.5 V 0 Z"/>
      <!-- A -->
      <path d="M 73.2,0 H 75.1 L 79.6,11.5 H 77.7 L 76.6,8.5 H 71.6 L 70.5,11.5 H 68.6 L 73.2,0 Z M 74.1,2.1 L 72.2,7.0 H 76.0 L 74.1,2.1 Z"/>
    </g>

    <!-- Right Tapered Line -->
    <path d="M 256,0 L 286,0.6 L 286,1.0 L 256,1.6 Z" fill="url(#grad-line-right)"/>
  </g>
</svg>
''';

/// Top orbital swoosh ring around the centerpiece.
const String orbitalTopRingSvg = '''
<svg viewBox="0 0 390 844" width="390" height="844" xmlns="http://www.w3.org/2000/svg">
  <path d="M 160,342 C 198,315 247,305 264,319 C 272,326 269,339 261,347 C 264,337 262,328 253,324 C 234,316 196,325 160,342 Z" fill="#ffffff"/>
</svg>
''';

/// Bottom orbital swoosh ring around the centerpiece.
const String orbitalBottomRingSvg = '''
<svg viewBox="0 0 390 844" width="390" height="844" xmlns="http://www.w3.org/2000/svg">
  <path d="M 101,416 C 86,435 90,460 120,461 C 155,462 196,445 223,430 C 191,443 151,452 124,448 C 103,445 96,432 101,416 Z" fill="#ffffff"/>
</svg>
''';

/// Reusable 4-point concave ambient star symbol (width 32, height 32, centered at 0,0).
const String sparkleStarSvg = '''
<svg viewBox="-16 -16 32 32" width="32" height="32" xmlns="http://www.w3.org/2000/svg">
  <path d="M 0,-16 C 0.8,-4.2 4.2,-0.8 16,0 C 4.2,0.8 0.8,4.2 0,16 C -0.8,4.2 -4.2,0.8 -16,0 C -4.2,-0.8 -0.8,-4.2 0,-16 Z" fill="#464646"/>
</svg>
''';

/// Finale accent star at top-right of centerpiece (white, exactly matching koma-animated-splashscreen.svg).
const String finaleStarSvg = '''
<svg viewBox="0 0 390 844" width="390" height="844" xmlns="http://www.w3.org/2000/svg">
  <g transform="translate(294, 344)">
    <path d="M 0,-15 C 0.9,-3.8 3.8,-0.9 15,0 C 3.8,0.9 0.9,3.8 0,15 C -0.9,3.8 -3.8,0.9 -15,0 C -3.8,-0.9 -0.9,-3.8 0,-15 Z" fill="#ffffff"/>
  </g>
</svg>
''';
