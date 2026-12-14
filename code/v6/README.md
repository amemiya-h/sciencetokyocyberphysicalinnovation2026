# v6 edge detection

An alternative groove-edge detector that plugs into the existing `+groove`
pipeline. Nothing in `+groove` or the existing examples is changed: v6 only
replaces the step that finds the groove edges in each frame, and every other
step (geometry, registration, averaging, odd/even noise, linking, unwinding,
audio) is the existing code.

| Step | Existing (`groove.mosaic.frameEdges` / `groove.scan.extractEdges`) | v6 |
| --- | --- | --- |
| Edge position | where brightness crosses a threshold | peak of the brightness gradient |
| Sub-pixel | linear interpolation between 2 pixels | log-parabola through 3 gradient values |
| False edges | width range only | edge direction, strength gate, expected-width pairing |
| Dust | — | width gate: sudden width changes over ~60 µm of groove are removed and bridged |
| Smoothing | — | optional Tikhonov on the final edges (off by default in the examples) |

## Run it

From the repository root:

- `code/examples/process_freehand_video_50x_v6.m` — the same as
  `process_freehand_video_50x.m`, with v6 edges. Writes to
  `results/runs/<video>_v6/` (`edges_v6.mat`, `result_v6.mat`, `audio_v6.wav`),
  so the original run's files are never overwritten.
- `code/examples/compare_v6_on_video.m` — runs both detectors on the same
  video and prints their odd/even noise per band side by side.

In your own script, swap one call:

```matlab
s = v6_settings(cfg);                                   % v6 options, documented in the file
[ring, report] = v6_process_freehand(source, cfg, s);   % was groove.processFreehand(source, cfg)
% motorised route with a known frame angle:
% ring = v6_process_ring(source, cfg, s);               % was groove.processRing(source, cfg)
```

Use a different `cfg.run.edgeCache` file from the original run (the examples
use `edges_v6.mat`): the cached edges are different.

## Files

- `v6_process_freehand.m`, `v6_process_ring.m` — drop-in versions of
  `groove.processFreehand` and `groove.processRing`
- `v6_settings.m` — all v6 options
- `v6_frame_edges.m`, `v6_extract_edges.m`, `v6_edge_pairs.m`,
  `v6_width_gate.m`, `v6_expected_width.m` — the detector
- `v6_tikhonov_ring.m`, `tikhonov_centreline.m`, `lcurve_corner.m`,
  `hat_trace.m`, `estimate_noise.m` — optional Tikhonov smoothing
