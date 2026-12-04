# Source

The JSON files in this directory are converted from the test suite of
[llhttp](https://github.com/nodejs/llhttp), the HTTP parser used by Node.js.

- Upstream repository: https://github.com/nodejs/llhttp.git
- Upstream commit: `2c4ac104bc4364883eef38c3ce0141be10409e4d` (2026-12-03)
- Source files: `test/request/*.md` and `test/response/*.md`
- License: MIT (Copyright © 2018 Fedor Indutny)

Conversion is done by `scripts/convert-llhttp.py`, which is kept in the
repository so the conversion can be redone when llhttp updates. The script
decodes each case's input with the exact pipeline llhttp's own test runner
(`test/md-test.ts`) applies, so the JSON input is byte-for-byte what llhttp
feeds its parser.

Each JSON file holds one case:
- `input`: base64-encoded bytes to feed the parser.
- `expected`: the log lines llhttp's parser produces, one per line.
- `kind`: `request` or `response`.
- `finish`: whether the case calls `finish()` at the end.
- `lenient`: the lenient options the case enables.
- `pause`, `skipBody`, `noScan`: llhttp test-runner flags.

The MIT license text is reproduced below.

## MIT License

MIT License

Copyright © 2018 Fedor Indutny

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
