%PROCESS_FREEHAND_VIDEO_50X_V6  As process_freehand_video_50x.m, with v6 edge detection.
%
% Identical to process_freehand_video_50x.m except that each frame's groove
% edges come from the v6 detector (gradient peak with sub-pixel fit, edge
% direction and strength checks, expected-width pairing and a width gate
% against dust) instead of groove.mosaic.frameEdges. Registration,
% averaging, the odd/even noise measurement, unwinding and audio are the
% unchanged +groove code. Run from the repository root. Edit the marked
% lines. Writes edges_v6.mat (cache), result_v6.mat and audio_v6.wav into
% results/runs/<video name>_v6/, so the original run's files are untouched.

clear; clc;
codeDir = fileparts(fileparts(mfilename('fullpath')));   % the 'code' folder
addpath(codeDir, fullfile(codeDir, 'v6'));                % +groove and the v6 edge detector

% --- Setup (EDIT) -------------------------------------------------------------
videoFile = 'data/keyence_recording/20261027_184833.avi';
cfg = groove.defaultConfig();
cfg.camera.pixelSizeUm      = 148.8 / 50;   % Keyence VHX: 148.8 um / magnification
cfg.camera.spindleDirection = 'down';
s = v6_settings(cfg);
% s.expectedWidthUm = 60;    % optional: otherwise measured from the first frame

[~, runName] = fileparts(videoFile);
runFolder = fullfile('results', 'runs', [runName '_v6']);
if ~exist(runFolder, 'dir'), mkdir(runFolder); end
cfg.run.edgeCache = fullfile(runFolder, 'edges_v6.mat');

% --- Process -----------------------------------------------------------------
source = groove.io.videoFrameSource(videoFile);
[ring, report, s] = v6_process_freehand(source, cfg, s);
disp(table(report.noise.bandHz, report.noise.signalUm, report.noise.noiseUm, report.noise.snrDb, ...
    'VariableNames', {'bandHz', 'signalUm', 'noiseUm', 'snrDb'}));

% --- Audio -------------------------------------------------------------------
cfg.audio.noiseProfile = report.noise;
audio = groove.audio.edgesToAudio(ring, cfg);
audio = groove.audio.resampleTo(audio, ring.sampleRate, 48000);
audio = max(-1, min(1, audio));
audiowrite(fullfile(runFolder, 'audio_v6.wav'), audio, 48000, 'BitsPerSample', 16);
save(fullfile(runFolder, 'result_v6.mat'), 'ring', 'report', 's', '-v7.3');
fprintf('Wrote %s\n', fullfile(runFolder, 'audio_v6.wav'));
