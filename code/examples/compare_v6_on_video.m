%COMPARE_V6_ON_VIDEO  Original and v6 edge detection on the same real video.
%   Runs the hand-turned route twice on one recording: once exactly as the
%   original examples/process_freehand_video_50x.m does, once with v6
%   edges. Everything after the edges (registration, averaging, odd/even
%   noise, unwinding, audio) is their code in both runs, so the noise
%   tables and the WAV files differ only because of the edge detector.
%
%   Real recordings have no truth, so the comparison is:
%     - turns recovered and seconds of audio
%     - their odd/even noise measurement, band by band (lower noise and
%       higher SNR = better edges)
%     - share of samples dropped as clicks
%     - two WAV files to listen to
%
%   Run from the repository root. Edit the marked lines. Writes into
%   results/runs/<video name>_compare/.

clear; clc;
codeDir = fileparts(fileparts(mfilename('fullpath')));   % the 'code' folder
addpath(codeDir, fullfile(codeDir, 'v6'));                % +groove and the v6 edge detector

% --- Setup (EDIT, same values as their example) ---------------------------
videoFile = 'data/keyence_recording/20261027_184833.avi';
cfg = groove.defaultConfig();
cfg.camera.pixelSizeUm      = 148.8 / 50;    % Keyence VHX: 148.8 um / magnification
cfg.camera.spindleDirection = 'down';
outRate = 48000;                             % WAV sample rate
useFrames = [];                              % [] = all; e.g. 1:300 for a quick look
                                             % (needs > 1 revolution to unwind)

[~, runName] = fileparts(videoFile);
runFolder = fullfile('results', 'runs', [runName '_compare']);
if ~exist(runFolder, 'dir'), mkdir(runFolder); end

source = groove.io.videoFrameSource(videoFile);
if ~isempty(useFrames)
    source = groove.io.subsetFrameSource(source, useFrames);
end

% --- Groupmate's run --------------------------------------------------------
cfgA = cfg;
cfgA.run.edgeCache = fullfile(runFolder, 'edges_original.mat');
tA = tic;
[ringA, reportA] = groove.processFreehand(source, cfgA);
secondsA = toc(tA);

% --- v6 run ------------------------------------------------------------------
cfgB = cfg;
cfgB.run.edgeCache = fullfile(runFolder, 'edges_v6.mat');
s = v6_settings(cfgB);
tB = tic;
[ringB, reportB, s] = v6_process_freehand(source, cfgB, s);
secondsB = toc(tB);

% --- Side-by-side noise table ----------------------------------------------
nA = reportA.noise;  nB = reportB.noise;
fprintf('\n%-14s | %-30s | %-30s\n', '', 'original', 'v6');
fprintf('%-14s | %9s %9s %9s | %9s %9s %9s\n', 'band (Hz)', 'signal um', 'noise um', 'SNR dB', ...
        'signal um', 'noise um', 'SNR dB');
for k = 1:size(nA.bandHz, 1)
    fprintf('%6.0f-%-7.0f | %9.3f %9.4f %9.1f | %9.3f %9.4f %9.1f\n', nA.bandHz(k, :), ...
        nA.signalUm(k), nA.noiseUm(k), nA.snrDb(k), nB.signalUm(k), nB.noiseUm(k), nB.snrDb(k));
end
fprintf('\nturns: original %d, v6 %d\n', ringA.numTurns, ringB.numTurns);
fprintf('audio: original %.1f s, v6 %.1f s\n', numel(ringA.inner) / ringA.sampleRate, ...
        numel(ringB.inner) / ringB.sampleRate);
fprintf('dropped as clicks: original %.2f%%, v6 %.2f%%\n', 100 * reportA.clickFraction, ...
        100 * reportB.clickFraction);
fprintf('time: original %.0f s, v6 %.0f s\n', secondsA, secondsB);

% --- Audio, each with its own measured noise filter ------------------------
cfgA.audio.noiseProfile = reportA.noise;
audioA = groove.audio.resampleTo(groove.audio.edgesToAudio(ringA, cfgA), ringA.sampleRate, outRate);
cfgB.audio.noiseProfile = reportB.noise;
audioB = groove.audio.resampleTo(groove.audio.edgesToAudio(ringB, cfgB), ringB.sampleRate, outRate);
audiowrite(fullfile(runFolder, 'audio_original.wav'), max(-1, min(1, audioA)), outRate, 'BitsPerSample', 16);
audiowrite(fullfile(runFolder, 'audio_v6.wav'), max(-1, min(1, audioB)), outRate, 'BitsPerSample', 16);
save(fullfile(runFolder, 'compare.mat'), 'ringA', 'reportA', 'ringB', 'reportB', 's', '-v7.3');

% --- Noise by band, plotted -------------------------------------------------
figure;
centres = sqrt(prod(nA.bandHz, 2));
semilogx(centres, nA.noiseUm * 1e3, 'o-', centres, nB.noiseUm * 1e3, 's-', 'LineWidth', 1.2);
xlabel('Frequency band centre (Hz)'); ylabel('Noise of the averaged edge (nm rms)');
legend('original (threshold edges)', 'v6 (gradient edges)', 'Location', 'northwest');
title('Measured noise (odd vs even frames), same video'); grid on;
fprintf('Results in %s\n', runFolder);
