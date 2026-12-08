function [audio, stats] = cleanDemoAudio(side, report, cfg)
%CLEANDEMOAUDIO  Physics-based artifact cleanup for listening/demo playback.
%
%   [audio, stats] = groove.audio.cleanDemoAudio(side, report, cfg)
%
%   Leaves the canonical metrology output untouched and builds a cleaner
%   listening version using strictly physical / statistical rules (no AI):
%     1. Per-ring Wiener filtering: interpolates each virtual ring's own
%        measured split-half noise curve smoothly from outer to inner grooves,
%        removing inner-groove treble hiss where SNR drops below 0 dB.
%     2. Local impulse declicking: bridges isolated <5 ms spikes exceeding
%        8x the local median absolute deviation (dust pops / seam clicks).
%     3. Non-music artifact ducking (smooth 150 ms raised-cosine fades):
%        - Common-mode tracking/scuff blasts: L/R corr > 0.92 & flatness > 0.36
%          (-30 dB duck)
%        - Pure broadband hiss / silent track gaps: flatness > 0.55 (-24 dB duck)
%     4. Final loudness normalization after noise blasts are removed.

% --- 1. Unfiltered (no global noiseFilter yet) RIAA audio from edges -----
rawCfg = cfg;
rawCfg.audio.noiseProfile = [];
audio = groove.audio.edgesToAudio(side, rawCfg);
fs    = side.sampleRate;

% --- 2. Time-varying per-ring Wiener filter (metrology-grounded) ---------
if isfield(report, 'rings') && numel(report.rings) >= 2
    audio = perRingWiener(audio, fs, report.rings);
elseif isfield(report, 'noise') && ~isempty(report.noise)
    audio = groove.audio.noiseFilter(audio, fs, report.noise);
end

% --- 3. Local impulse declicker (dust pops & seam thumps) ----------------
[audio, clickFrac] = localDeclick(audio, fs);

% --- 4. Smooth ducking of broadband tracking blasts & hiss-only gaps -----
[audio, duckInfo] = duckNonMusic(audio, fs);

% --- 5. Resample to 48 kHz and normalize cleanly -------------------------
audio = groove.audio.resampleTo(audio, fs, 48000);
peakTarget = cfg.audio.peakLevel;
level = sort(abs(audio(:)));
level = level(round(0.999 * numel(level)));
if level > 0
    audio = max(-1, min(1, audio * (peakTarget / level)));
end

stats.clickFraction = clickFrac;
stats.blastFraction = duckInfo.blastFraction;
stats.hissFraction  = duckInfo.hissFraction;
stats.rmsDb         = 20 * log10(sqrt(mean(audio(:).^2) + 1e-12));
end


function out = perRingWiener(audio, fs, ringReps)
% Smoothly interpolate each ring's measured split-half Wiener gain across time.
block = 4096;
hop   = block / 2;
taper = (0.5 - 0.5 * cos(2*pi * (0:block - 1) / block)).';
freq  = abs([0:block/2, -block/2 + 1:-1].' * fs / block);

K = numel(ringReps);
kernel = ones(1, 9) / 9;
gains  = zeros(block, K);
for k = 1:K
    n = ringReps{k}.noise;
    tot = conv(n.totalPower, kernel, 'same');
    rnd = conv(n.noisePower, kernel, 'same');
    g   = max(0, 1 - rnd ./ max(tot, eps));
    g   = conv(g, kernel, 'same');
    gains(:, k) = interp1(n.frequencyHz, g, freq, 'linear', 0);
end

numSamples = size(audio, 1);
padded = [zeros(hop, size(audio, 2)); audio; zeros(block, size(audio, 2))];
out    = zeros(size(padded));
starts = 1:hop:(size(padded, 1) - block + 1);
nBlocks = numel(starts);
for b = 1:nBlocks
    pos = 1 + (K - 1) * (b - 1) / max(nBlocks - 1, 1);
    k0  = floor(pos);
    k1  = min(K, k0 + 1);
    a   = pos - k0;
    g   = (1 - a) * gains(:, k0) + a * gains(:, k1);
    piece = starts(b) : starts(b) + block - 1;
    spec  = fft(padded(piece, :) .* taper);
    out(piece, :) = out(piece, :) + real(ifft(spec .* g));
end
out = out(hop + (1:numSamples), :);
end


function [audio, frac] = localDeclick(audio, fs)
% Bridge isolated high-frequency transient spikes (> 8x local MAD, < 5 ms).
[N, C] = size(audio);
win = max(16, round(0.05 * fs));   % 50 ms local scale window
pad = max(3, round(0.0015 * fs));  % 1.5 ms bridge half-width
badAll = false(N, C);
for ch = 1:C
    x = audio(:, ch);
    d = [0; diff(x)];
    % Coarse block MAD (fast, pure MATLAB, no toolbox)
    nBlk = ceil(N / win);
    blkScale = zeros(nBlk, 1);
    for b = 1:nBlk
        i1 = (b - 1) * win + 1;
        i2 = min(N, b * win);
        blkScale(b) = 1.4826 * median(abs(d(i1:i2))) + 1e-6;
    end
    blkCtr = ((1:nBlk).' - 0.5) * win;
    locScale = interp1(blkCtr, blkScale, (1:N).', 'linear', 'extrap');
    spike = abs(d) > 8.0 * locScale;
    % Only bridge brief spikes (<= 8 ms), never sustained loud passages
    if any(spike)
        dil = conv(double(spike), ones(2*pad + 1, 1), 'same') > 0;
        chg = diff([0; double(dil); 0]);
        st  = find(chg == 1);
        en  = find(chg == -1) - 1;
        maxSpikeLen = round(0.010 * fs);
        for m = 1:numel(st)
            if (en(m) - st(m) + 1) <= maxSpikeLen
                i0 = max(1, st(m) - 1);
                i1 = min(N, en(m) + 1);
                x(i0:i1) = linspace(x(i0), x(i1), i1 - i0 + 1).';
                badAll(i0:i1, ch) = true;
            end
        end
        audio(:, ch) = x;
    end
end
frac = mean(badAll(:));
end


function [audio, info] = duckNonMusic(audio, fs)
% Detect broadband common-mode tracking blasts and hiss-only gaps in 0.5 s windows
% and apply smooth raised-cosine attenuation.
N   = size(audio, 1);
win = round(0.50 * fs);
hop = round(0.10 * fs);
nfft = 1024;
wFft = 0.5 - 0.5 * cos(2*pi * (0:nfft - 1).' / (nfft - 1));
fBin = (0:nfft/2).' * (fs / nfft);
band = (fBin >= 150) & (fBin <= 3000);

starts = 1:hop:max(1, N - win + 1);
M = numel(starts);
flat = zeros(M, 1);
corr = zeros(M, 1);
for i = 1:M
    s = starts(i);
    e = min(N, s + win - 1);
    L = audio(s:e, 1);
    R = audio(s:e, 2);
    mono = 0.5 * (L + R);
    sL = std(L); sR = std(R);
    if sL > 1e-7 && sR > 1e-7
        corr(i) = mean((L - mean(L)) .* (R - mean(R))) / (sL * sR);
    end
    % Average Welch PSD across 50%-overlapping 1024-sample sub-frames
    nSub = max(1, floor((numel(mono) - nfft) / (nfft / 2)) + 1);
    P = zeros(nfft/2 + 1, 1);
    for j = 1:nSub
        p1 = (j - 1) * (nfft / 2) + 1;
        p2 = min(numel(mono), p1 + nfft - 1);
        seg = zeros(nfft, 1);
        seg(1:(p2 - p1 + 1)) = mono(p1:p2);
        S = fft(seg .* wFft);
        P = P + abs(S(1:nfft/2 + 1)).^2;
    end
    P = P(band) / nSub + 1e-18;
    flat(i) = exp(mean(log(P))) / mean(P);
end

isBlast = (corr > 0.92) & (flat > 0.36);
isHiss  = (flat > 0.55) & ~isBlast;

% Target per-window gain: -30 dB on tracking blasts, -24 dB on pure hiss gaps
winGain = ones(M, 1);
winGain(isHiss)  = 10^(-24 / 20);
winGain(isBlast) = 10^(-30 / 20);

% Expand briefly (+/-1 hop = 0.1 s) around blasts so onset/release transients duck too
if any(isBlast)
    bDil = conv(double(isBlast), [1; 1; 1], 'same') > 0;
    winGain(bDil) = min(winGain(bDil), 10^(-30 / 20));
end

% Interpolate gain smoothly to audio samples and low-pass with 150 ms Hann kernel
centres = starts(:) + win / 2;
gSample = interp1(centres, winGain, (1:N).', 'linear', 'extrap');
gSample = min(max(gSample, 10^(-30 / 20)), 1);
fadeLen = max(16, round(0.15 * fs));
kFade   = 0.5 - 0.5 * cos(2*pi * (0:fadeLen - 1).' / (fadeLen - 1));
kFade   = kFade / sum(kFade);
gSmooth = conv(gSample, kFade, 'same');
% Keep boundary gain clean
halfF = ceil(fadeLen / 2);
gSmooth(1:halfF)           = gSample(1:halfF);
gSmooth(end-halfF+1:end)   = gSample(end-halfF+1:end);

audio = audio .* gSmooth;
info.blastFraction = mean(isBlast);
info.hissFraction  = mean(isHiss);
end
