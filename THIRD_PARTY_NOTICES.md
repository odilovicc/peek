# Third-party notices

Parts of Peek are adapted from **Glance** — https://github.com/jonnyoo/glance
(MIT License, Copyright (c) Jonathan Zhou). The lock-screen window code in Glance is itself
adapted from **SkyLightWindow** — https://github.com/Lakr233/SkyLightWindow (MIT).

The face model is not included in this repository; `scripts/fetch-model.sh` downloads it into
`Peek/Models/`. It is Glance's Core ML conversion of InsightFace's `w600k_mbf`
ArcFace model (https://github.com/deepinsight/insightface). InsightFace's pretrained models are
licensed for non-commercial research use only — fine for this personal project, not for distribution.

The full MIT license text of Glance is reproduced below.

MIT License

Copyright (c) 2026 Jonathan Zhou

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
