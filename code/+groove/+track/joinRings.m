function [joined, score] = joinRings(outerRing, innerRing, cfg)
%JOINRINGS  Splice two overlapping rings into one continuous groove.
%
%   [joined, score] = groove.track.joinRings(outerRing, innerRing, cfg)
%
%   The last turns of the outer ring and the first turns of the inner ring
%   are the same physical groove. The first turn of the inner ring is
%   searched for inside the outer ring by correlating the band-limited
%   groove wiggle; the outer ring is cut there and the inner ring appended.
%   This also absorbs any difference in starting angle between the two scans.
%
%   A constant radial offset between the rings (stage positioning error)
%   is measured in the overlap and removed from the inner ring, so groove
%   position stays continuous.

assert(outerRing.samplesPerRev == innerRing.samplesPerRev, ...
    'Both rings must use the same sample rate.');
perRev = innerRing.samplesPerRev;
fs     = innerRing.sampleRate;

% Band-limited groove velocity (diff removes slow spiral drift without DC
% edge transients; low-pass at 2.5 kHz removes high-frequency upsampling
% noise where lower-resolution scans have low SNR).
rawWiggle = @(ring) diff((ring.inner + ring.outer) / 2);
if fs > 6000
    [bLo, aLo] = groove.audio.biquad('lowpass', 2500, fs);
    pad = min(200, floor(perRev / 10));
    wiggle = @(ring) groove.audio.zeroPhaseFilter(bLo, aLo, rawWiggle(ring), pad);
else
    wiggle = rawWiggle;
end
innerWig = wiggle(innerRing);
outerWiggle = wiggle(outerRing);

% Pick a lively 1-turn template from the first half of innerRing so a
% quiet inter-track gap on turn 1 cannot spoil the correlation match.
nInnerTurns = floor(numel(innerWig) / perRev);
candMax = max(1, min(nInnerTurns, max(1, floor(nInnerTurns / 2))));
turnEnergy = zeros(1, candMax);
for t = 1:candMax
    seg = innerWig((t - 1) * perRev + 1 : t * perRev);
    turnEnergy(t) = sum(seg.^2);
end
[maxE, bestTurn] = max(turnEnergy);
if turnEnergy(1) >= 0.5 * maxE
    bestTurn = 1;
end
tmplOffset = (bestTurn - 1) * perRev;
template = innerWig(tmplOffset + 1 : min(tmplOffset + perRev, numel(innerWig)));

% The radius says roughly where the inner ring begins inside the outer one;
% the correlation then only has to settle the exact sample.
[searchFirst, searchLast] = searchWindow(outerRing, innerRing, cfg.join.searchTurns);
[cut, score] = groove.util.findLag(outerWiggle(searchFirst:searchLast), template);
cut = cut + searchFirst - 1 - tmplOffset;
% If shifting back by tmplOffset lands before sample 1, clamp to overlap start
innerStart = 1;
if cut < 1
    innerStart = 2 - cut;
    cut = 1;
end
if score < cfg.join.minScore
    warning('groove:track:weakJoin', ...
        'Rings overlap with a match score of only %.2f; the join may be wrong. Check that the rings overlap by at least one full turn.', score);
end

overlapLen = min(numel(outerRing.inner) - cut + 1, numel(innerRing.inner) - innerStart + 1);
overlapLen = min(overlapLen, perRev);
overlapOut = cut : (cut + overlapLen - 1);
overlapIn  = innerStart : (innerStart + overlapLen - 1);
centreOuter = (outerRing.inner(overlapOut) + outerRing.outer(overlapOut)) / 2;
centreInner = (innerRing.inner(overlapIn)  + innerRing.outer(overlapIn))  / 2;
radialOffset = median(centreOuter - centreInner);

joined = outerRing;
joined.inner = [outerRing.inner(1:cut-1), innerRing.inner(innerStart:end) + radialOffset];
joined.outer = [outerRing.outer(1:cut-1), innerRing.outer(innerStart:end) + radialOffset];
if isfield(outerRing, 'bridged') && isfield(innerRing, 'bridged')
    joined.bridged = [outerRing.bridged(1:cut-1), innerRing.bridged(innerStart:end)];
elseif isfield(joined, 'bridged')
    joined = rmfield(joined, 'bridged');
end
joined.numTurns = numel(joined.inner) / perRev;
joined.filledFraction = NaN;   % not tracked across joins
end


function [first, last] = searchWindow(outerRing, innerRing, searchTurns)
% Samples of the outer ring among which the inner ring's start is sought.
perRev = innerRing.samplesPerRev;
turnMean = @(ring, turn) mean(ring.inner((turn-1)*perRev + (1:perRev)) ...
                            + ring.outer((turn-1)*perRev + (1:perRev))) / 2;
outerMeans = arrayfun(@(turn) turnMean(outerRing, turn), 1:floor(outerRing.numTurns));
[~, matchingTurn] = min(abs(outerMeans - turnMean(innerRing, 1)));

expected = (matchingTurn - 1) * perRev + 1;
reach    = round(searchTurns * perRev);
first = max(1, expected - reach);
last  = min(numel(outerRing.inner) - 1, expected + reach + perRev);
if isinf(searchTurns)
    first = 1;
    last  = numel(outerRing.inner) - 1;
end
end
