# Changelog

## [1.2.0] - 2026-12-21

- Added an optional, rebindable Open Vitals shortcut that shows the overview on the Droppy shelf.

## [1.1.0] - 2026-11-17

- Added Quit and Restart buttons to each row of the breakdown's app list, shown on hover. Apps are asked to quit the normal way; a bare process is stopped only after a confirmation.
- Counted WebKit's helper processes (web content, graphics and networking) toward the app that opened them, so a browser built on WebKit shows under its own name and icon.
- Spread the three lines out to fill the height when Vitals shares a shelf row, with taller graphs.

## [1.0.0] - 2026-11-17

- Showed CPU, GPU and memory on the shelf, each with a graph of the last five minutes.
- Sampled in the background from the moment Droppy starts and saved the history between launches, so every graph opens full.
- Opened a breakdown on click: apps using the CPU or GPU, or apps by memory, with per-core load, GPU renderer and tiler load, memory pressure, compressed memory, cached files and swap.
- Drew a compact three-line version with small graphs beside other widgets in a shelf row.
