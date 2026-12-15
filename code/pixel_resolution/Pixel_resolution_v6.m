% RESOLUTION_SWEEP  Coarsest pixel size that still gives acceptable audio.
% Needs music_excerpt.wav in the same folder (24 kHz stereo clip).
clear; clc;
d = dir('Repositories/sciencetokyo*');
addpath(genpath(fullfile(d(1).folder, d(1).name, 'code')));
assert(exist('v6_settings','file')==2, 'v6 files not found: pull the latest repo');
groove.defaultConfig();

%% Settings
magnification = [50 45 40 35 30 25 20 15 10];            % Keyence magnifications to test
pixelUm       = 148.8 ./ magnification;      % pixel size on the record (um)
fovMm     = [1.6 0.6];         % field of view [rows, cols] in mm, kept the same for every size
bandHz    = [100 4000];        % frequency band that matters for recognising the music
minSnrDb  = 15;                % pass threshold on SNR in that band (dB): set it by listening
rmsUm     = 1.8;               % rms groove wiggle per channel (um)

%% Music: cut a real clip into the groove
% The pipeline plays an edge back as velocity, 20 Hz high-pass, then RIAA, so
% undo that here and the played-back groove sounds like the clip.
[x, fsA] = audioread('music_excerpt.wav');
n = size(x, 1);
f = (0:n-1)' * fsA / n;
f(f > fsA/2) = f(f > fsA/2) - fsA;
s = 2i * pi * f;
H = (1 + s*318e-6) ./ ((1 + s*3180e-6) .* (1 + s*75e-6));
H = H / abs((1 + 2i*pi*1000*318e-6) / ((1 + 2i*pi*1000*3180e-6) * (1 + 2i*pi*1000*75e-6)));
D = fft(x) ./ (s .* H);
D(abs(f) < 20, :) = 0;                      % no drift below 20 Hz
dispUm = real(ifft(D));
dispUm = rmsUm * dispUm ./ std(dispUm);     % scale each channel to rmsUm
tA = (0:n-1)' / fsA;
T  = n / fsA;                               % the clip repeats every T seconds

% Peak groove velocity this gives: compare with info.peakVelocityCmS from
% groove.audio.edgesToAudio on your real recording, and change rmsUm to match.
velocityMmS = real(ifft(fft(dispUm * 1e-3) .* s));
fprintf('Simulated peak groove velocity: %.1f / %.1f cm/s\n', max(abs(velocityMmS)) / 10);

%% Record (same as forward_model_physics, with the clip as the music)
disc.startRadiusMm  = 101.0;
disc.pitchUm        = 120;
disc.grooveWidthUm  = 60;
disc.eccentricityUm = 40;
disc.rpm            = 100/3;
disc.leftUm  = @(t) interp1(tA, dispUm(:, 1), mod(t, T), 'linear', 0);
disc.rightUm = @(t) interp1(tA, dispUm(:, 2), mod(t, T), 'linear', 0);
truth.disc = disc;

%% Sweep
snrDb = nan(numel(pixelUm), 2);
for i = 1:numel(pixelUm)
    p = pixelUm(i);

    geom.pixelSizeUm       = p;
    geom.framesPerRev      = 1300;
    geom.radiusMm          = 100;
    geom.spindleDirection  = 'up';
    geom.motionDirection   = 'left';
    geom.playbackDirection = true;

    scene.frameSize  = round(fovMm * 1000 / p);
    scene.precompute = true;

    try
        source = physics_frame_source(disc, geom, scene);

        cfg = groove.defaultConfig();
        cfg.camera.pixelSizeUm          = geom.pixelSizeUm;
        cfg.turntable.framesPerRev      = geom.framesPerRev;
        cfg.ring.radiusMm               = geom.radiusMm;
        cfg.camera.spindleDirection     = geom.spindleDirection;
        cfg.camera.motionDirection      = geom.motionDirection;
        cfg.turntable.playbackDirection = geom.playbackDirection;
        cfg.record.rpm                  = disc.rpm;
        cfg.audio.sampleRate            = 24000;
        cfg.detect.maxGlintUm           = max(8, p);   % keep the glint allowance at >= 1 pixel

        s    = v6_settings(cfg);
        ring = v6_process_ring(source, cfg, s);
        m = score_against_truth(ring, truth, false);

        % Turn the recovered and the true edges into audio with the pipeline's own chain
        fs = ring.sampleRate;
        nS = numel(ring.inner);
        theta = (m.offsetSamples + (0:nS-1)) * 2*pi * disc.rpm / 60 / fs;
        [tIn, tOut] = synthetic_groove_edges(disc, theta);
        trueRing = struct('inner', tIn, 'outer', tOut, 'sampleRate', fs);
        aRec  = groove.audio.edgesToAudio(ring, cfg);
        aTrue = groove.audio.edgesToAudio(trueRing, cfg);

        k = round(0.05 * nS):round(0.95 * nS);
        for c = 1:2
            snrDb(i, c) = bandsnr(aRec(k, c), aTrue(k, c), fs, bandHz);
        end
        tag = round(148.8 / p);
        fn1 = sprintf('v6_rec_%dx.wav',  tag);
        fn2 = sprintf('v6_true_%dx.wav', tag);
        audiowrite(fullfile(tempdir, fn1), aRec,  fs);
        audiowrite(fullfile(tempdir, fn2), aTrue, fs);
        copyfile(fullfile(tempdir, fn1), fn1);
        copyfile(fullfile(tempdir, fn2), fn2);

        fprintf('pixel %4.1f um: rms error %.3f um, SNR %.1f / %.1f dB in %d-%d Hz\n', ...
            p, m.rmsUm, snrDb(i, :), bandHz);
    catch err
        fprintf('pixel %4.1f um: failed (%s)\n', p, err.message);
    end
end

%% Result: largest pixel size where it and every smaller size pass
passes = all(snrDb >= minSnrDb, 2);      % failed runs (NaN) count as fails
first = find(~passes, 1);
if isempty(first)
    fprintf('All sizes passed: test larger pixels.\n');
elseif first == 1
    fprintf('No size passed: test smaller pixels or lower the threshold.\n');
else
    fprintf('Minimum resolution: up to %g um pixels pass; %g um fails.\n', ...
        pixelUm(first - 1), pixelUm(first));
end


function d = bandsnr(y, yTrue, fs, band)
% SNR (dB) of y against yTrue inside a frequency band, after the best level match
y = y(:);  yTrue = yTrue(:);
n = numel(y);
f = (0:n-1)' * fs / n;
f(f > fs/2) = f(f > fs/2) - fs;
keep = abs(f) >= band(1) & abs(f) <= band(2);
y     = real(ifft(fft(y) .* keep));
yTrue = real(ifft(fft(yTrue) .* keep));
g = (y' * yTrue) / (y' * y);
d = 10 * log10(sum(yTrue.^2) / sum((yTrue - g * y).^2));
end
