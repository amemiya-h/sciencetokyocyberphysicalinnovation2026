function [low, high, col, score] = v6_edge_pairs(P, s)
%V6_EDGE_PAIRS  Groove edge pairs in many brightness profiles at once.
%   [low, high, col, score] = v6_edge_pairs(P, s)
%
%   P      image block; every COLUMN is one profile across the grooves
%          (rows run across the grooves, land bright, grooves dark)
%   s      v6_settings
%   low, high  sub-pixel row positions of each groove's two edges
%              (low < high), one entry per groove found in any column
%   col        the column each pair came from
%   score      the pair's v5 score (higher = more convincing)
%
%   The v5 detector, vectorised over columns (no loop per profile):
%   1. smooth each profile with a Gaussian (across the groove only)
%   2. gradient; candidate edges = local peaks of |gradient|
%   3. drop edges weaker than minStrengthRatio x the typical edge
%   4. sub-pixel: vertex of the parabola through the peak and neighbours
%      (of |gradient| as in v5, or of log|gradient|: s.subPixel)
%   5. a falling edge (bright -> dark) is paired with one of the next few
%      rising edges in the same column, the one whose width is closest to
%      the expected width (v5 score: strength - 0.5 x width penalty)
%   6. each rising edge is used once: the better-scoring pair keeps it

[height, numCols] = size(P);
px = s.pixelUm;

% 1. Gaussian smoothing along the rows, edges padded by repetition
sigma = s.profileSmoothUm / px;
if sigma > 0.3
    half = ceil(3 * sigma);
    g = exp(-(-half:half).^2 / (2 * sigma^2));
    g = g(:) / sum(g);
    padded = [repmat(P(1, :), half, 1); P; repmat(P(end, :), half, 1)];
    P = conv2(padded, g, 'valid');
end

% 2. Gradient (central difference) and its local peaks
G = zeros(height, numCols);
G(2:end-1, :) = (P(3:end, :) - P(1:end-2, :)) / 2;
A = abs(G);
isPeak = false(height, numCols);
isPeak(3:end-2, :) = A(3:end-2, :) > A(2:end-3, :) & A(3:end-2, :) >= A(4:end-1, :);

% 3. Strength gate against the typical edge of this block
values = sort(A(isPeak), 'descend');
if isempty(values)
    low = []; high = []; col = []; score = [];
    return
end
typical = values(max(1, round(0.1 * numel(values))));   % a strong, real edge
isPeak = isPeak & A >= s.minStrengthRatio * typical;

% 4. Sub-pixel position of every surviving peak
[r, c] = find(isPeak);
index = r + height * (c - 1);
e0 = A(index); em = A(index - 1); ep = A(index + 1);
if strcmpi(s.subPixel, 'gaussian')
    % fit the parabola to log|gradient|: exact for a Gaussian-shaped peak,
    % which is what a smoothed edge gives, so less 'pixel locking'
    [fm, f0, fp] = deal(log(max(em, eps)), log(max(e0, eps)), log(max(ep, eps)));
else
    [fm, f0, fp] = deal(em, e0, ep);                       % v5: plain parabola
end
curvature = fm - 2 * f0 + fp;
shift = zeros(size(r));
ok = curvature < 0;
shift(ok) = 0.5 * (fm(ok) - fp(ok)) ./ curvature(ok);
shift = min(max(shift, -0.5), 0.5);
position = r + shift;
isRise = G(index) > 0;           % dark -> bright going down the rows
strength = e0 / typical;

% Sort all edges by (column, row)
[~, order] = sort(c * (height + 1) + position);
position = position(order); c = c(order); isRise = isRise(order); strength = strength(order);
n = numel(position);

% 5. Pair each falling edge with the best of the next few rising edges
expected = s.expectedPx;
minW = s.minWidthUm / px;
maxW = s.maxWidthUm / px;
falls = find(~isRise);
bestScore = -Inf(numel(falls), 1);
bestPartner = zeros(numel(falls), 1);
for k = 1:s.pairLookAhead
    j = falls + k;
    valid = j <= n;
    jj = j; jj(~valid) = 1;
    width = position(jj) - position(falls);
    valid = valid & c(jj) == c(falls) & isRise(jj) & width >= minW & width <= maxW;
    sc = (strength(falls) + strength(jj)) / 2 - 0.5 * abs(width - expected) / expected;
    better = valid & sc > bestScore;
    bestScore(better) = sc(better);
    bestPartner(better) = jj(better);
end
paired = bestPartner > 0;
f = falls(paired); p = bestPartner(paired); sc = bestScore(paired);

% 6. A rising edge belongs to one groove only: keep its best-scoring pair
[~, byScore] = sort(sc, 'descend');
[~, firstUse] = unique(p(byScore), 'first');
keep = byScore(firstUse);
f = f(keep); p = p(keep); sc = sc(keep);
[~, back] = sort(c(f) * (height + 1) + position(f));
f = f(back); p = p(back); sc = sc(back);

low = position(f);
high = position(p);
col = c(f);
score = sc;
end
