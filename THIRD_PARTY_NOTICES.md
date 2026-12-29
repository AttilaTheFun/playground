# Third-party notices

## ZeroKit

The Living Typography sample adapts the editorial text and circular text
exclusion algorithm from [ZeroKit Lab 10](https://github.com/OskarGroth/ZeroKit/blob/4966070b5ba759eb63e158c43121865d7001c4cf/Sources/ZeroKitShowcase/Labs/Lab10_LivingTextAndXRay.swift).
The sample also includes the license so it travels with exported projects.

MIT License

Copyright (c) 2026 Oskar Groth / Cindori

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

## Browser source player

The player includes [FTLS](https://github.com/AttilaTheFun/ftls) under
the [Apache License 2.0](tools/shaker_game/Apache-2.0.txt). The
[pin](web/remix/ftls.json) identifies the source archive and compiled
module. The player includes the FTLS license, the
[Swift runtime license](tools/shaker_game/Swift-LICENSE.txt) and
[WASI C library notices](tools/shaker_game/WASI-LICENSES.txt) in its
downloads. The notices come from the Swift 6.4.2 toolchain and
[wasi-libc at the wasi-sdk-31 revision](https://github.com/WebAssembly/wasi-libc/tree/2fc32bc81b9f07f8d9525edea59bfbaf760c06d6).

## Headless Swift game player

The Bazel CLI includes the [FTLS](https://github.com/AttilaTheFun/ftls)
compiler libraries under the [Apache License 2.0](tools/shaker_game/Apache-2.0.txt).
The [player pin](web/remix/ftls.json) identifies their revision.

It uses [WasmKit 0.5.0](https://github.com/swiftwasm/WasmKit/tree/0.5.0)
with Isomer's host linking patch. The WasmKit, WasmParser, WasmTypes and
_CWasmKit targets come from that distribution. Its MIT license and
notices follow. The Apache license above also covers the Swift System
and Swift Syntax material in the upstream notices.

MIT License

Copyright (c) 2020 Akio Yasui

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

```text
-------------------------------------------------------------------------------
This product contains a derivation of the utility code from Swift System.

  * LICENSE (Apache License 2.0):
    * https://www.apache.org/licenses/LICENSE-2.0
  * HOMEPAGE:
    * https://github.com/apple/swift-system

-------------------------------------------------------------------------------
This product contains a derivation of the list of Swift keywords from Swift Syntax.

  * LICENSE (Apache License 2.0):
    * https://www.apache.org/licenses/LICENSE-2.0
  * HOMEPAGE:
    * https://github.com/apple/swift-syntax

```
