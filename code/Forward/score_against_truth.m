function m = score_against_truth(ring, truth, verbose)
%SCORE_AGAINST_TRUTH  How well an inverse model recovered the synthetic groove.
%   m = score_against_truth(ring, truth)
%   m = score_against_truth(ring, 'path/to/truth.mat')
%
%   Works with ANY inverse model. It only needs the recovered edges:
%     ring.inner, ring.outer  edge radii (mm) of the unwound groove, one value
%                             per playback sample, in playback order
%     ring.sampleRate         playback samples per second
%   (the ring struct from the groupmate's processRing/processFreehand and
%   from v6 already has these; build one from any other model's output).
%   truth is the struct saved by forward_model_physics (or its file).
%
%   The recovered groove's starting point is unknown (it depends on where
%   the inverse model starts unwinding), so it is first ALIGNED to the truth
%   by matching the groove wiggle: cross-correlation over +/- 2 turns around
%   the turn its radius points to, refined to a fraction of a sample.
%
%   m.offsetSamples  where the recovered groove starts in the truth (samples)
%   m.rmsUm          random edge error, um (each edge's constant offset removed)
%   m.biasInUm, m.biasOutUm   constant offset of each edge (apparent width)
%   m.p99Um          99th percentile of the random error
%   m.bandHz, m.bandNm   error per frequency band (nm rms, mean of both edges)
%   m.snrDb          [left right] audio SNR against playback of the true groove
%                    (velocity, RIAA, 20 Hz - 20 kHz), level-matched
%   m.crosstalkDb    worst leakage of one channel into the other (dB)
%   m.durationS      seconds of audio scored

if ischar(truth) || isstring(truth)
    S = load(truth);  truth = S.truth;
end
if nargin < 3, verbose = true; end
disc = truth.disc;
if ~isfield(disc, 'leftUm'), disc.leftUm = str2func(disc.leftUmText); end
if ~isfield(disc, 'rightUm'), disc.rightUm = str2func(disc.rightUmText); end

fs = ring.sampleRate;
inner = double(ring.inner(:)');  outer = double(ring.outer(:)');
n = numel(inner);
dTheta = 2*pi * disc.rpm / 60 / fs;                 % playback angle per sample

% --- 1. Align: which turn, and where in it --------------------------------
nRev = round(2*pi / dTheta);
seg = min(n, 2 * nRev);                             % use up to 2 turns to align
c = (inner(1:seg) + outer(1:seg)) / 2;
turnGuess = (disc.startRadiusMm - mean(c(1:min(seg, nRev)))) / (disc.pitchUm * 1e-3);
theta0 = 2*pi * (turnGuess - 2);                    % search window start
win = seg + 4 * nRev;
thetaWin = theta0 + (0:win - 1) * dTheta;
[tIn, tOut] = synthetic_groove_edges(disc, thetaWin);
% match the wiggle of each edge (first differences remove the spiral)
lag = best_lag(diff(inner(1:seg)), diff(outer(1:seg)), diff(tIn), diff(tOut));
m.offsetSamples = (theta0 / dTheta) + lag;
theta = (m.offsetSamples + (0:n-1)) * dTheta;
[tIn, tOut] = synthetic_groove_edges(disc, theta);

% --- 2. Edge errors ---------------------------------------------------------
eIn = 1e3 * (inner - tIn);  eOut = 1e3 * (outer - tOut);            % um
m.biasInUm = mean(eIn);  m.biasOutUm = mean(eOut);
e = [eIn - mean(eIn), eOut - mean(eOut)];
m.rmsUm = sqrt(mean(e.^2));
s = sort(abs(e));  m.p99Um = s(max(1, round(0.99 * numel(s))));
if m.rmsUm > 0.3 * disc.pitchUm
    warning('score:align', 'Large error (%.1f um): the alignment may have failed.', m.rmsUm);
end

bands = [30 100; 100 300; 300 1000; 1000 3000; 3000 6000; 6000 10000; 10000 15000; 15000 20000];
bands = bands(bands(:, 1) < fs / 2, :);  bands(:, 2) = min(bands(:, 2), fs / 2);
p = zeros(1, size(bands, 1));
f = (0:n-1) * fs / n;
for side = {eIn - mean(eIn), eOut - mean(eOut)}
    X = abs(fft(side{1})).^2 / n^2;
    for b = 1:size(bands, 1)
        in = f >= bands(b, 1) & f < bands(b, 2);
        p(b) = p(b) + sum(X(in));          % one-sided half of each edge's band power
    end
end
m.bandHz = bands;  m.bandNm = 1e3 * sqrt(p);

% --- 3. Audio: same playback chain on the recovered and true edges ----------
L  = playback(inner, fs);  R  = playback(outer, fs);
LT = playback(tIn, fs);    RT = playback(tOut, fs);
k = max(1, round(0.05 * n)):round(0.95 * n);
m.snrDb = [snr(L(k), LT(k)), snr(R(k), RT(k))];
% crosstalk: how much of the true left signal is in the right result, and v.v.
lT = LT(k)';  rT = RT(k)';
cL = [lT rT] \ L(k)';   cR = [lT rT] \ R(k)';
m.crosstalkDb = max(20*log10(abs(cR(1)) / abs(cL(1))), 20*log10(abs(cL(2)) / abs(cR(2))));
m.durationS = n / fs;

if verbose
    fprintf(['%.1f s scored | edge error %.3f um rms (99%% %.3f) | bias %+.2f / %+.2f um | ' ...
             'audio SNR L %.1f R %.1f dB | crosstalk %.0f dB\n'], m.durationS, m.rmsUm, m.p99Um, ...
             m.biasInUm, m.biasOutUm, m.snrDb, m.crosstalkDb);
end
end


function lag = best_lag(aIn, aOut, bIn, bOut)
% Lag (samples, sub-sample) of the short series a inside the long series b,
% from the summed cross-correlation of both edges, via FFT.
na = numel(aIn);  nb = numel(bIn);
N = 2^nextpow2(na + nb);
r = real(ifft(fft(bIn, N) .* conj(fft(aIn, N)) + fft(bOut, N) .* conj(fft(aOut, N))));
r = r(1:nb - na + 1);
[~, i] = max(r);
lag = i - 1;
if i > 1 && i < numel(r)                         % parabolic refinement
    den = r(i-1) - 2*r(i) + r(i+1);
    if den < 0, lag = lag + 0.5 * (r(i-1) - r(i+1)) / den; end
end
end


function y = playback(edgeMm, fs)
% Turntable chain on one edge: velocity, RIAA playback curve, 20 Hz - 20 kHz
x = edgeMm(:)' - mean(edgeMm);
n = numel(x);  N = 2^nextpow2(2 * n);
f = (0:N-1) * fs / N;  f(f > fs/2) = f(f > fs/2) - fs;
X = fft(x, N);
s = 2i * pi * f;
H = (1 + s * 318e-6) ./ ((1 + s * 3180e-6) .* (1 + s * 75e-6));
H = H / abs((1 + 2i*pi*1000*318e-6) / ((1 + 2i*pi*1000*3180e-6) * (1 + 2i*pi*1000*75e-6)));
band = abs(f) >= 20 & abs(f) <= min(20000, 0.45 * fs);
X(~band) = 0;
X(band) = X(band) .* s(band) .* H(band);
y = real(ifft(X));  y = y(1:n);
end


function d = snr(y, yTrue)
g = (y * yTrue') / (y * y');                    % best level match
d = 10 * log10(sum(yTrue.^2) / sum((yTrue - g * y).^2));
end
