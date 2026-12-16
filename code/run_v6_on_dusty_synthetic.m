%RUN_V6_ON_DUSTY_SYNTHETIC  Run the latest v6 inverse model on a forward-model
%   output folder (with or without dust) and score it against truth.mat.
%
%   Put this file in the repository's code/Forward folder and run it from
%   there, or anywhere as long as codeDir below points at the repo's 'code'.
%   Edit section 1 only.

clear; close all; clc;

%% 1. EDIT
codeDir = fileparts(fileparts(mfilename('fullpath')));    % the repo's 'code' folder
folder  = fullfile(pwd, 'synthetic_coaxial_37.2x_dust5'); % forward-model output folder
useAvi  = true;      % true: read record.avi like a real recording
                     % false: read record_frames.mat / PNG frames if saved

%% 2. PATHS
addpath(codeDir);                         % +groove (the original pipeline)
addpath(fullfile(codeDir, 'v6'));         % v6 edge detector
addpath(fullfile(codeDir, 'Forward'));    % synthetic_frame_source, score_against_truth

%% 3. INPUT AND THE SETTINGS IT NEEDS (all taken from truth.mat)
S = load(fullfile(folder, 'truth.mat'));  truth = S.truth;
if useAvi
    source = groove.io.videoFrameSource(fullfile(folder, 'record.avi'));
else
    source = synthetic_frame_source(folder);
end
fprintf('%d frames of %d x %d pixels, %.3f um per pixel\n', ...
        source.numFrames, source.frameSize, truth.geom.pixelSizeUm);

cfg = groove.defaultConfig();
cfg.camera.pixelSizeUm          = truth.geom.pixelSizeUm;
cfg.turntable.framesPerRev      = truth.geom.framesPerRev;
cfg.ring.radiusMm               = truth.geom.radiusMm;
cfg.camera.spindleDirection     = truth.geom.spindleDirection;
cfg.camera.motionDirection      = truth.geom.motionDirection;
cfg.turntable.playbackDirection = truth.geom.playbackDirection;
cfg.record.rpm                  = truth.disc.rpm;
cfg.audio.sampleRate            = 24000;   % same as the earlier synthetic runs

%% 4. v6 (motorised route: one known angle per frame)
s = v6_settings(cfg);
s.tikhonovFMax = Inf;      % off, as in the earlier runs (it would be skipped at 24 kHz anyway)
ring = v6_process_ring(source, cfg, s);

%% 5. SCORE
m = score_against_truth(ring, truth);
fprintf('\nv6 on %s\n', folder);
fprintf('  edge error rms      %.3f um\n', m.rmsUm);
fprintf('  edge error 99%%      %.3f um\n', m.p99Um);
fprintf('  audio SNR L / R     %.1f / %.1f dB\n', m.snrDb);
fprintf('  crosstalk           %.0f dB\n', m.crosstalkDb);
fprintf('  turns recovered     %d\n', ring.numTurns);

figure('Color', 'w');
c = sqrt(prod(m.bandHz, 2));
semilogx(c, m.bandNm, 's-', 'LineWidth', 1.3); grid on;
xlabel('Frequency band (Hz)'); ylabel('Edge error (nm rms)');
title(sprintf('v6 edge error per band, total %.3f \\mum rms', m.rmsUm));

%% 6. SAVE
save(fullfile(folder, 'v6_result.mat'), 'ring', 'm');
audio = groove.audio.edgesToAudio(ring, cfg);
audio = max(-1, min(1, audio));
audiowrite(fullfile(folder, 'v6_audio.wav'), audio, round(ring.sampleRate), 'BitsPerSample', 16);
fprintf('Saved v6_result.mat and v6_audio.wav in %s\n', folder);
