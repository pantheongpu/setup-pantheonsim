# PantheonSim for GitHub Actions

[![Test](https://github.com/pantheongpu/setup-pantheonsim/actions/workflows/test.yml/badge.svg)](https://github.com/pantheongpu/setup-pantheonsim/actions/workflows/test.yml)
[![Release](https://img.shields.io/github/v/release/pantheongpu/setup-pantheonsim)](https://github.com/pantheongpu/setup-pantheonsim/releases)
[![License](https://img.shields.io/github/license/pantheongpu/setup-pantheonsim)](LICENSE)

GitHub's hosted runners have no GPU, so GPU code usually goes untested until
someone has a card free. This action gives a job simulated NVIDIA or AMD GPUs,
so CUDA and HIP code compiles and its tests run on every push and pull request,
on the standard `ubuntu-24.04` and `ubuntu-22.04` runners.

The GPUs are simulated by [PantheonSim](https://pantheonsim.com), an open-source
GPU simulator that runs unmodified programs on the CPU.
`nvidia-smi` and `rocm-smi` report the GPUs you asked for. Your compiler is the
real one. Your test suite runs as it is.

**What it is:** a setup step that installs a GPU simulator and a compiler on a standard Linux runner, so CUDA and HIP tests run without a GPU. **What it isn't:** a way to measure performance, and not a replacement for a run on a physical GPU before a release (see [Things to know](#things-to-know)).

## CUDA

```yaml
jobs:
  cuda-tests:
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v4
      - uses: pantheongpu/setup-pantheonsim@v0
        with:
          gpu: nvidia/h100
          count: 2
      - run: |
          nvcc -arch=compute_90 my_test.cu -o my_test
          ./my_test
```

## HIP

Name an AMD Instinct card and the action installs ROCm's own `hipcc`:

```yaml
      - uses: pantheongpu/setup-pantheonsim@v0
        with:
          gpu: amd/mi300x
      - run: |
          hipcc --offload-arch=gfx942 my_test.hip -o my_test
          ./my_test
```

## CMake and ctest

Projects build and test as they are. CMake's own CUDA language support
works, and `ctest` runs the programs directly:

```yaml
      - uses: pantheongpu/setup-pantheonsim@v0
        with:
          gpu: nvidia/t4
      - run: |
          cmake -S . -B build -G Ninja
          cmake --build build
          ctest --test-dir build --output-on-failure
```

For HIP, the action installs only ROCm's compiler: it extracts `hsa-rocr-dev`
(the HSA runtime's CMake config) but not `hsa-rocr` (the `libhsa-runtime64.so`
it names), and not `comgr`. Projects that call `find_package(hip)` have had to
install `comgr` and `hsa-rocr` from AMD's repository (already configured by
the action) in a step after this one.

## Inputs

| Input | Default | Meaning |
| --- | --- | --- |
| `gpu` | `nvidia/t4` | The GPU to simulate: `nvidia/t4`, `nvidia/a100`, `nvidia/h100`, `nvidia/b200`, `amd/mi300x`, `amd/mi350x` and [all 48](https://pantheonsim.com/gpus/) |
| `count` | `1` | How many GPUs |
| `cuda-toolkit` | `apt` on 24.04, `12.6` on 22.04 | `apt` installs Ubuntu's toolkit; `12.6` or `13.0` installs that `nvcc` from NVIDIA; `none` uses one the job already installed |
| `rocm` | `7.1` for AMD | The ROCm version whose `hipcc` to install; `none` uses one the job already installed |
| `prebuilt` | `true` | Use the prebuilt simulator, checked against `checksums/prebuilt.sha256`; `false` always builds from source |
| `library-path` | `true` | Puts the simulator's libraries on `LD_LIBRARY_PATH`, so programs run directly as well as under `vgpu run` |

## What the prebuilt simulator is checked against

When the simulator this action pins has a prebuilt release, the first run
downloads it from the
[PantheonSim release](https://github.com/pantheongpu/pantheonsim/releases)
instead of building it. The expected sha256 of every such tarball is listed in
[`checksums/prebuilt.sha256`](checksums/prebuilt.sha256), inside this
repository's own commit. The action downloads the tarball for the runner and
toolkit, hashes it, and fails if the hash differs from that list. It does not
trust a checksum file from the release page, so a replaced release asset is
caught. Where the list has no build for a runner and toolkit (or the file is
missing from the release), the simulator is built from source at the commit this
action pins, as with `prebuilt: 'false'`.

**Current state: no prebuilt binary is used.** The simulator this release pins
(`fba948da`) is 32 commits after the v0.2.1 release, and no release carries
prebuilt tarballs for it, so `checksums/prebuilt.sha256` has no entries and
every job builds the simulator from source. The manifest is filled in by
`scripts/update-manifest.sh` once the pin is a released simulator that has
tarballs for the supported runners and toolkits (`ubuntu22.04` and `ubuntu24.04`;
CUDA `none`, `12.0`, `12.6`, `13.0`).

**What this protects against, and what it does not.** The checksums are taken
from the same GitHub release as the tarballs, at the time the pin is updated,
and are then fixed in this repository's commit. Pinning this action by full
commit SHA therefore protects against a release asset being replaced afterwards.
It does not protect against a compromised pin (a malicious commit of this
action), or against a release that was malicious when its checksums were taken.
It is not a signature: the PantheonSim releases carry no signatures or build
attestations that this action could verify.

`scripts/update-manifest.sh` regenerates the list after the simulator pin in
`action.yml` changes: it downloads the release's tarballs and hashes them
itself. The `a wrong checksum fails` job in the test workflow runs the check
against the real v0.2.1 tarballs (`tests/v0.2.1.sha256`): a matching list is
accepted, a list with a wrong sum is refused and a list with no builds falls
back to a source build.

## Things to know

- **Build for an architecture the card supports.** `compute_75` runs on a T4
  and every newer NVIDIA card, `compute_90` needs Hopper. On AMD, `gfx942` is
  the MI300X and MI325X, `gfx950` the MI350X.
- **It checks behaviour, not performance.** Timings mean nothing here. Keep a
  run on physical GPUs before a release.
- **Check return codes in your tests.** An unsupported call returns its CUDA or
  HIP error and prints why, so a test that ignores the code can still pass.
- **PyTorch.** PyTorch for ROCm loads on
  a simulated MI300X and runs common ops through its libraries. PyTorch's
  CUDA 13 build needs `cuda-toolkit: '13.0'` (the simulator's libraries take
  their sonames from the job's toolkit) and runs only under
  `vgpu run --preload`: run directly, it loads
  NVIDIA's own CUDA runtime, which finds no driver. Under `--preload`,
  importing some packages crashes
  ([pantheonsim#597](https://github.com/pantheongpu/pantheonsim/issues/597)).
  Numba works.
- **Known limits.** What does not work, each with its issue, is in
  [docs/status.md](https://github.com/pantheongpu/pantheonsim/blob/main/docs/status.md).
- **Linux runners only.** Container jobs work too. The first run builds the
  simulator; later runs restore it from the cache.

## Versions

`@v0` follows the latest `v0.x.y` release. Each release pins a simulator
version that was tested with it, so nothing changes under your workflow
until you move to a new release. Pin an exact release, such as `@v0.1.0`,
to control when that happens.

## Setup time

The action step, measured on GitHub's hosted runners in this repository's
[tests](https://github.com/pantheongpu/setup-pantheonsim/actions/workflows/test.yml)
(6 runs, 2026-10-27 to 2026-11-12) and the simulator's own
[action tests](https://github.com/pantheongpu/pantheonsim/actions/workflows/action.yml)
(9 runs, 2026-11-11 and 12):

| Runner, GPU | First run (builds the simulator) | Later runs (from the cache) |
| --- | --- | --- |
| `ubuntu-24.04`, NVIDIA | 13 to 22 min | 1.3 to 1.8 min |
| `ubuntu-24.04`, AMD | 8 to 13 min | 0.6 to 0.7 min |
| `ubuntu-22.04`, NVIDIA | 18 to 23 min | 3.0 min |
| `ubuntu-22.04`, AMD | 9 to 15 min | 0.8 min |

The cache belongs to your repository and is keyed on the simulator's source,
so the first run after moving to a new release of this action is a first run
again. Releases of the simulator are gaining prebuilt binaries
([pantheongpu/pantheonsim#599](https://github.com/pantheongpu/pantheonsim/issues/599)):
once this action pins one of those, a first run downloads and checks the
binary instead of building it (the whole step took 0.5 to 3 minutes in the
simulator's checks of those binaries), with nothing to change in your workflow.

More detail: [pantheonsim.com/ci](https://pantheonsim.com/ci/).
Questions and bugs: [pantheongpu/pantheonsim](https://github.com/pantheongpu/pantheonsim/issues).

Apache-2.0. CUDA and NVIDIA are trademarks of NVIDIA Corporation. AMD, Instinct
and ROCm are trademarks of Advanced Micro Devices, Inc. PantheonSim is not
affiliated with or endorsed by NVIDIA or AMD.
