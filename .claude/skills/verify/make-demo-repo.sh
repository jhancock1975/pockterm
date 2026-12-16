#!/bin/bash
# Rebuilds /tmp/pockterm-demo, the neutral "aurora" repo the App Store
# screenshots cd into, so no real home-directory contents appear in them.
# /tmp is wiped on reboot; run this before any capture.
set -euo pipefail
D=/tmp/pockterm-demo
rm -rf "$D"; mkdir -p "$D"/{src,public,tests}; cd "$D"
git init -q -b main
git config user.name aurora; git config user.email aurora@example.com
printf 'node_modules\n.env\n' > .gitignore
printf '# aurora\n\nA tiny web service.\n' > README.md
cat > package.json <<'EOF'
{
  "name": "aurora",
  "version": "1.0.0",
  "main": "src/server.js"
}
EOF
printf '<!doctype html>\n<title>aurora</title>\n' > public/index.html
git add -A; git commit -q -m "Initial commit"
cat > src/server.js <<'EOF'
const http = require('http');
http.createServer((req, res) => res.end('ok')).listen(3000);
EOF
printf "const assert = require('assert');\nassert.ok(true);\n" > tests/server.test.js
git add -A; git commit -q -m "Add server and tests"
printf "// TODO: graceful shutdown\n" >> src/server.js
printf 'PORT=3000\n' > .env.example
echo "demo repo ready at $D"
