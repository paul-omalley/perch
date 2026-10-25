#!/bin/bash
cd "$(dirname "$0")"
{ cat parts/p1.html; echo "<script>"; cat parts/p2.js parts/p3.js parts/p4.js; echo "</script></body></html>"; } > index.html
