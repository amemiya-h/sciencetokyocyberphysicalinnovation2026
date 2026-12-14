function ring = v6_tikhonov_ring(ring, s)
%V6_TIKHONOV_RING  v5's Tikhonov step on each edge of a ring.
%   ring = v6_tikhonov_ring(ring, s)
%
%   Each edge (one stereo channel) is fitted with the v5 Tikhonov
%   centreline solver: second-difference penalty, alpha from the cut-off
%   frequency s.tikhonovFMax. Here a sample is one audio sample, so the
%   cut-off in radians per sample is wc = 2 pi fMax / fs, and
%   alpha = 1 / (2 - 2 cos wc) (the 'audio' rule of v5).
%   Gaps were already bridged by the unwinding; samples that were bridged
%   (ring.bridged, hand-turned route) get zero weight, so Tikhonov fills
%   them with the smoothest curve instead of a straight line.
%   Skipped when the cut-off is not below half the sample rate.

fs = ring.sampleRate;
if isempty(s.tikhonovFMax) || ~isfinite(s.tikhonovFMax) || s.tikhonovFMax >= 0.45 * fs
    if ~isempty(s.tikhonovFMax) && isfinite(s.tikhonovFMax)
        fprintf('v6: Tikhonov skipped (cut-off %.0f Hz is not below %.0f Hz)\n', ...
                s.tikhonovFMax, 0.45 * fs);
    end
    return
end
wc = 2 * pi * s.tikhonovFMax / fs;
alpha = 1 / (2 - 2 * cos(wc));
w = ones(size(ring.inner));
if isfield(ring, 'bridged')
    w(ring.bridged) = 0;
end
block = 2^18;                               % solve in overlapping blocks
ring.inner = blockwise(ring.inner, w, alpha, block);
ring.outer = blockwise(ring.outer, w, alpha, block);
ring.tikhonovAlpha = alpha;
fprintf('v6: Tikhonov on both edges, cut-off %.0f Hz, alpha %.3g\n', s.tikhonovFMax, alpha);
end


function y = blockwise(x, w, alpha, block)
% Long rings are solved in overlapping blocks to keep memory modest; the
% overlap (2000 samples) is far longer than the filter's reach.
n = numel(x);
overlap = 2000;
y = x;
start = 1;
while start <= n
    first = max(1, start - overlap);
    last = min(n, start + block - 1 + overlap);
    xs = tikhonov_centreline(1e3 * x(first:last), w(first:last), alpha) / 1e3;   % mm -> um -> mm
    keep = start:min(n, start + block - 1);
    y(keep) = xs(keep - first + 1);
    start = start + block;
end
end
