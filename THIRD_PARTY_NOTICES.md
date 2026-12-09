# Third-party notices

## Velopack 1.2.161

The C header at `include/Velopack.h` and the Dart bindings derived from it use
the [Velopack C API](https://github.com/velopack/velopack/tree/1.2.161).
The desktop build hook downloads the upstream native SDK from the
[Velopack release](https://github.com/velopack/velopack/releases/tag/1.2.161)
and bundles the target library in the consuming app.

Keep this notice when redistributing the Velopack library. The source and
license information for its Rust dependencies is available from the
[upstream Cargo lockfile](https://github.com/velopack/velopack/blob/1.2.161/Cargo.lock).
The Dart dependencies are resolved separately by pub and each ships its license
with its own package.

### Velopack license

Copyright © 2021 Caelan Sayler
Copyright © 2024 Velopack Ltd.

Permission is hereby granted,  free of charge,  to any person obtaining a
copy of this software and associated documentation files (the "Software"),
to deal in the Software without restriction, including without limitation
the rights to  use, copy, modify, merge, publish, distribute, sublicense,
and/or sell copies of the Software, and to permit persons to whom the
Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
DEALINGS IN THE SOFTWARE.
