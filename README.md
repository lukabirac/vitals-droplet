# Vitals

CPU, GPU and memory on Droppy's shelf, each with a graph of the last five
minutes, and the apps behind each number one click away.

## Vitals on the Droppy shelf

Captured directly in Droppy. The overview shows all three metrics; each tile opens its own full five-minute graph and per-app breakdown.

![Vitals overview with separate CPU, GPU, and memory graphs](docs/screenshots/vitals-droppy-overview.png)

| CPU | GPU | Memory |
| --- | --- | --- |
| [![CPU history, per-core load, and apps using CPU](docs/screenshots/vitals-droppy-cpu.png)](docs/screenshots/vitals-droppy-cpu.png) | [![GPU history, renderer and tiler load, and apps using GPU](docs/screenshots/vitals-droppy-gpu.png)](docs/screenshots/vitals-droppy-gpu.png) | [![Memory history, memory pressure, and memory by app](docs/screenshots/vitals-droppy-memory.png)](docs/screenshots/vitals-droppy-memory.png) |

## What it shows

- **Overview.** Three tiles: CPU load, GPU utilisation and memory used, each
  with its current value and a five-minute graph.
- **Breakdown.** Click a tile. CPU shows user and system load, a bar per
  performance and efficiency core, and the apps using CPU. GPU shows renderer
  and tiler load and the apps using the GPU. Memory shows pressure, compressed
  memory, cached files, swap, and the apps holding the most memory. Switch
  between the three with the pills at the top; the × button returns to the
  overview.
- **In a row.** Beside other widgets, Vitals shows three lines with a small
  graph each; click one for its top three apps.

## Keyboard shortcut

In **Droppy → Settings → Shortcuts**, search for **Open Vitals** and assign a key combination. It opens the Vitals overview on the shelf. No keys are bound by default.

## How the graphs stay full

Vitals samples every two seconds from the moment Droppy starts, not when the
shelf opens, and saves the last five minutes to its own container, so the
graphs are full the first time you look, even right after Droppy relaunches.
The per-app breakdown, the only costly read, runs only while the widget is on
screen.

App usage follows Activity Monitor's conventions: helpers and renderers count
toward their app, CPU is a percentage of one core, and memory is the physical
footprint. Processes owned by other users (root daemons) are not readable
without privileges and are left out of the CPU and memory lists.

## Install in Droppy

1. Download [Vitals.droplet.zip](https://github.com/lukabirac/vitals-droplet/releases/download/v1.2.0/Vitals.droplet.zip) and unzip it.
2. In Droppy, open **Settings → Store → Local Droplets** and drop in **Vitals.droplet**.
3. Approve the local build when Droppy prompts, then add Vitals to your shelf.

Requires **Droppy 15.3 or later** on **macOS 14 or later**. The download contains a universal bundle for Apple silicon and Intel. This is an unsigned local build, not a Droppy Store release; Droppy may ask for approval again when it restarts.

## Build from source

With the [DroppyKit CLI](https://gitlab.com/droppyformac1/droppykit) and a Swift 6.2 toolchain installed, run `droppykit build` from the repository root. The resulting bundle is `.build/Vitals.droplet`.

[MIT license](LICENSE).
