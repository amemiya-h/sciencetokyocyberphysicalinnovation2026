%PROCESS_SPIRAL_VIDEO  Continuous-spiral CPI-TT-005 Keyence recording -> audio.
%
% One video of an entire side filmed in a continuous inward spiral on the
% pivoting-arm turntable rig (PLAY mode). Automatically tracks the rotating
% groove orientation, derotates frames horizontally, slides overlapping
% virtual-ring windows along the spiral, and splices them into one audio file.
%
% Run from the repository root. Writes orientation cache, result.mat and
% audio.wav into results/runs/<video name>/.

addpath(fileparts(fileparts(mfilename('fullpath'))));

cfg = groove.defaultConfig();

% --- Describe your setup (EDIT) -------------------------------------------
videoFile = 'data/keyence_recording/20261206_202141.avi';
magnification = 30;                         % Keyence VHX lens magnification (30 or 50)
cfg.camera.spindleDirection = 'left';       % where the spindle lies in the FIRST frame
                                            % ('left' for CPI-TT-005 vertical-groove framing)

% Optional: process only a slice of frames first to verify settings quickly
% (e.g. [500, 3200] covers ~1.5 revolutions near the outer rim in ~30 s).
% Leave empty [] to process the entire side.
cfg.spiral.frameRange = [];

% Keyence VHX pixel scale scales inversely with horizontal video resolution
% (148.8 / mag at 2048 px width -> 380.93 / mag at 800 px width).
source = groove.io.videoFrameSource(videoFile);
cfg.camera.pixelSizeUm = (148.8 / magnification) * (2048 / source.frameSize(2));
% At 800x600 (12.7 um/px), use ~1900 um half-width (~3 views/point, low lens distortion)
% and 48 kHz internal rate (well above the optical Nyquist limit, 2x faster).
cfg.mosaic.halfWidthUm = max(cfg.mosaic.halfWidthUm, 0.25 * min(source.frameSize) * cfg.camera.pixelSizeUm);
if cfg.camera.pixelSizeUm > 8
    cfg.audio.sampleRate = 48000;
end
fprintf('Video: %dx%d, %d frames | pixelSizeUm = %.3f um/px (%dx)\n', ...
    source.frameSize(2), source.frameSize(1), source.numFrames, cfg.camera.pixelSizeUm, magnification);

% Everything this run writes goes into results/runs/<video name>/.
[~, runName] = fileparts(videoFile);
runFolder = fullfile('results', 'runs', runName);
if ~exist(runFolder, 'dir'), mkdir(runFolder); end
cfg.run.edgeCache = fullfile(runFolder, 'edges.mat');

% --- Process ---------------------------------------------------------------
[side, report] = groove.processSpiral(source, cfg);

% How good was the scan? Signal against noise, by frequency band (ring 1).
disp(table(report.noise.bandHz, report.noise.signalUm, report.noise.noiseUm, report.noise.snrDb, ...
    'VariableNames', {'bandHz', 'signalUm', 'noiseUm', 'snrDb'}));

% --- Audio -----------------------------------------------------------------
cfg.audio.noiseProfile = report.noise;      % filter by the measured noise
audio = groove.audio.edgesToAudio(side, cfg);
audio = groove.audio.resampleTo(audio, side.sampleRate, 48000);
audio = max(-1, min(1, audio));
audiowrite(fullfile(runFolder, 'audio.wav'), audio, 48000, 'BitsPerSample', 16);
audiowrite(fullfile(runFolder, 'audio.mp3'), audio, 48000);
% Also write a physics-cleaned listening version (per-ring Wiener + burst/click ducking)
audioClean = groove.audio.cleanDemoAudio(side, report, cfg);
audiowrite(fullfile(runFolder, 'audio_cleaned.mp3'), audioClean, 48000);
save(fullfile(runFolder, 'result.mat'), 'side', 'report', '-v7.3');
fprintf('Wrote audio.wav, audio.mp3, and audio_cleaned.mp3 in %s\n', runFolder);
