function [ring, s] = v6_process_ring(source, cfg, s)
%V6_PROCESS_RING  v6 version of groove.processRing (motorised route).
%   [ring, s] = v6_process_ring(source, cfg, s)
%   source  frame source (groove.io.videoFrameSource, groove.sim.frameSource)
%   cfg     groove.defaultConfig() struct, set up as for the original code
%   s       v6_settings(cfg)
%   ring    same struct as groove.processRing returns, so
%           groove.track.joinRings, groove.audio.edgesToAudio and
%           groove.track.groovePosition work on it unchanged
%
%   v5 detector -> original linking -> v5 width gate ->
%   original unwinding -> optional Tikhonov on the final edges.

if ~isfield(s, 'expectedPx')
    s = v6_expected_width(groove.scan.buildKymograph(source, cfg, 1:min(source.numFrames, 400)), s);
end
edges = v6_extract_edges(source, cfg, s);
tracks = groove.track.linkTracks(edges, cfg);
spacingUm = 2 * pi * cfg.ring.radiusMm * 1e3 / tracks.samplesPerRev;   % groove length per sample
window = max(3, 2 * floor(round(s.widthWindowUm / spacingUm) / 2) + 1);
[tracks.inner, tracks.outer] = v6_width_gate(tracks.inner, tracks.outer, ...
    s.maxWidthChangeUm * 1e-3, window);
ring = groove.track.unwindRing(tracks, cfg);
ring = v6_tikhonov_ring(ring, s);
end
