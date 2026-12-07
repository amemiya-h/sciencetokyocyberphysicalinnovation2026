%FEED_INVERSE_MODELS_EXAMPLE  Use a saved synthetic record as input to inverse models.
%   This script is on the INVERSE side: the forward model has already run
%   (forward_model_physics.m) and saved its folder. Nothing here changes the
%   forward model's output; each inverse model just reads the files, as it
%   would read a real recording, and is then scored against truth.mat.
%
%   Run from the groupmate's 'code' folder (with +groove), with the
%   synthetic_record folder and the v6 folder on the path. Edit section 1.

clear; close all; clc;
addpath(pwd);

%% 1. WHICH SYNTHETIC RECORD (EDIT)
folder = fullfile(pwd, 'synthetic_coaxial_37.2x');      % output folder of the forward model
S = load(fullfile(folder, 'truth.mat'));
truth = S.truth;
source = synthetic_frame_source(folder);                % or groove.io.videoFrameSource(...avi)

%% 2. SETTINGS THE INVERSE MODELS NEED (copied from the truth file)
cfg = groove.defaultConfig();
cfg.camera.pixelSizeUm          = truth.geom.pixelSizeUm;
cfg.turntable.framesPerRev      = truth.geom.framesPerRev;
cfg.ring.radiusMm               = truth.geom.radiusMm;
cfg.camera.spindleDirection     = truth.geom.spindleDirection;
cfg.camera.motionDirection      = truth.geom.motionDirection;
cfg.turntable.playbackDirection = truth.geom.playbackDirection;
cfg.record.rpm                  = truth.disc.rpm;
cfg.audio.sampleRate            = 24000;

%% 3. GROUPMATE'S MODEL (motorised route)
ringA = groove.processRing(source, cfg);
fprintf('groupmate: ');
mA = score_against_truth(ringA, truth);

%% 4. v6 (same route, v5 edge detector)
s = v6_settings(cfg);  s.tikhonovFMax = Inf;
ringB = v6_process_ring(source, cfg, s);
fprintf('v6:        ');
mB = score_against_truth(ringB, truth);

%% 5. ANY OTHER MODEL
% Give score_against_truth a struct with the model's edges, one value per
% playback sample, in playback order:
%     ring.inner, ring.outer   edge radii (mm)
%     ring.sampleRate          samples per second
% It finds where in the groove the model started by itself.
%
% For a single-frame tracker (e.g. v5 on still frames), compare its edge
% rows in frame k with the true rows:
%     t = truth_edges_in_frame(truth, k);   % t.top, t.bottom: rows per column
%     img = source.read(k);                 % the frame the tracker sees
% Pixel size for such a tracker: truth.geom.pixelSizeUm (um per pixel).

%% 6. SIDE BY SIDE
fprintf('\n%-26s %12s %12s\n', '', 'groupmate', 'v6');
fprintf('%-26s %12.3f %12.3f\n', 'edge error rms (um)', mA.rmsUm, mB.rmsUm);
fprintf('%-26s %12.3f %12.3f\n', 'edge error 99% (um)', mA.p99Um, mB.p99Um);
fprintf('%-26s %12.1f %12.1f\n', 'audio SNR left (dB)', mA.snrDb(1), mB.snrDb(1));
fprintf('%-26s %12.1f %12.1f\n', 'audio SNR right (dB)', mA.snrDb(2), mB.snrDb(2));
fprintf('%-26s %12.0f %12.0f\n', 'crosstalk (dB)', mA.crosstalkDb, mB.crosstalkDb);
figure('Color', 'w');
c = sqrt(prod(mA.bandHz, 2));
semilogx(c, mA.bandNm, 'o-', c, mB.bandNm, 's-', 'LineWidth', 1.3); grid on;
xlabel('Frequency band (Hz)'); ylabel('Edge error (nm rms)');
legend('groupmate', 'v6', 'Location', 'northwest');
