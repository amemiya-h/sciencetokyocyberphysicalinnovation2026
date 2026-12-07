%FORWARD_MODEL_PHYSICS  Physics-based synthetic record video.
%   Makes a video of a turning record under a microscope, from the physics of
%   the groove, the lights and the camera, and saves it with the exact truth.
%   Any inverse model then reads the saved files as its input, exactly like
%   a real recording.
%
%   Sections
%     1. the record (groove size, spiral, music)
%     2. turntable and camera placement (pixel size, frames, directions)
%     3. camera optics and sensor         (camera POSITION VECTOR)
%     4. light sources                    (light POSITION VECTORS)
%     5. surface optics and groove shape
%     6. what to save
%     7. preview one frame
%     8. render and save the video
%     9. save the truth and the settings
%
%   OUTPUT (in the folder set in section 6)
%     record.avi       the video, 8-bit greyscale, uncompressed (lossless)
%     record_frames.mat  (optional) the same frames as a uint8 array
%     frames/          (optional) every frame as a PNG
%     truth.mat        everything needed to score an inverse model:
%                      disc, geom, scene, and the true edges sampled densely
%     settings.txt     the numbers an inverse model needs, written out
%
%   COORDINATES (mm), origin at the image centre on the record surface:
%     x along the image columns (the groove direction), y along the image
%     rows (across the grooves), z up from the record.

clear; close all; clc;

%% 1. THE RECORD
disc.startRadiusMm  = 101.0;     % groove centre radius at playback time zero (mm)
disc.pitchUm        = 120;       % spacing between neighbouring turns (um)
disc.grooveWidthUm  = 60;        % width at the surface whith no audio (um)
disc.eccentricityUm = 40;        % how far off-centre the pressing is (um)
disc.rpm            = 100/3;     % 33 1/3
% The music: each channel's displacement along its 45-degree wall (um) is a 
% function of playback time t (s). 
% Default: 1 kHz on the left; 440 Hz plus a slow sweep on the right.
disc.leftUm  = @(t) 3.0 * sin(2*pi*1000*t);
disc.rightUm = @(t) 2.0 * sin(2*pi*440*t) + 1.0 * sin(2*pi*(200*t + 15*t.^2));

%% 2. TURNTABLE AND CAMERA PLACEMENT
magnification          = 37.2;            % Keyence: pixel = 148.8 um / magnification
geom.pixelSizeUm       = 148.8 / magnification;   % = 4.0 um
geom.framesPerRev      = 1300;            % video frames per record revolution
geom.radiusMm          = 100.0;           % record radius at the image centre (mm)
geom.spindleDirection  = 'up';            % side of the image the record centre is on
geom.motionDirection   = 'left';          % way the groove moves through the image
geom.playbackDirection = true;            % record turns in playback direction

scene.frameSize  = [400 128];             % pixels: rows (across the grooves) x columns (along)
scene.numFrames  = 1400;                  % > framesPerRev for a full revolution
scene.startAngle = 0;                     % disc angle at the first frame (rad)

% Check: the groove must move less than one frame width per frame
stepMm = 2*pi*geom.radiusMm / geom.framesPerRev;
widthMm = scene.frameSize(2) * geom.pixelSizeUm * 1e-3;
fprintf('Groove moves %.3f mm per frame; frame is %.3f mm wide along the groove\n', stepMm, widthMm);
if stepMm >= widthMm
    warning('Frames do not overlap along the groove: raise framesPerRev or frameSize(2).');
end

%% 3. CAMERA OPTICS AND SENSOR
scene.camera       = [0, 0, 50];          % camera POSITION (mm): straight above, 50 mm up
scene.NA           = 0.15;                % numerical aperture: lens accepts light within asin(NA)
scene.wavelengthUm = 0.55;                % green light
scene.aberrationUm = 1.0;                 % extra lens blur (sigma, um)
scene.fullWell     = 6000;                % electrons per pixel at full scale (sets shot noise)
scene.readNoise    = 3;                   % electrons rms
scene.bits         = 8;                   % bit depth of the video
scene.glare        = 0.03;                % stray light, as a fraction of the land brightness
scene.exposureFraction = 0;               % 0 = no motion blur; 0.02 = shutter open 2% of a frame

%% 4. LIGHT SOURCES: one row per light, [x y z intensity] (mm, relative intensity)
lightSetup = 'coaxial';                   % 'coaxial', 'two lights', 'ring' or 'custom'
switch lightSetup
    case 'coaxial'                        % through the lens: a light at the camera
        scene.lights = [0, 0, 50, 1];
    case 'two lights'                     % like our early model: one each side of the grooves
        incidenceDeg = 20;                % angle from vertical
        h = 50 * tand(incidenceDeg);
        scene.lights = [0,  h, 50, 1;
                        0, -h, 50, 1];
    case 'ring'                           % ring light around the lens
        nRing = 8;  ringRadius = 20;  ringHeight = 40;
        a = (0:nRing-1)' * 2*pi / nRing;
        scene.lights = [ringRadius * cos(a), ringRadius * sin(a), ...
                        ringHeight * ones(nRing, 1), ones(nRing, 1) / nRing];
    case 'custom'
        scene.lights = [10, 5, 40, 1];    % EDIT: any number of rows
end

%% 5. SURFACE OPTICS AND GROOVE SHAPE
scene.n            = 1.53;                % refractive index of vinyl (Fresnel reflectance)
scene.roughDeg     = 3;                   % rms surface slope: how much reflections spread
scene.diffuse      = 0.02;                % diffuse (matte) reflectance
scene.doubleBounce = true;                % wall-to-wall bounce (90-degree groove only)
scene.wallDeg      = 45;                  % wall angle from horizontal (45 = 90-degree groove)
scene.bottomFlatUm = 2;                   % flat groove bottom (a thin bright line)
scene.dustPerMm2   = 0;                   % dust specks stuck to the record, per mm^2
scene.dustUm       = [2 10];              % dust radius range (um)
scene.sub          = 3;                   % sub-samples per pixel each way (pixel integration)
scene.seed         = 1;                   % random numbers (noise, dust)

%% 6. WHAT TO SAVE
outFolder   = fullfile(pwd, sprintf('synthetic_%s_%gx', strrep(lightSetup, ' ', '_'), magnification));
saveAvi     = true;                       % record.avi (MATLAB; lossless)
saveMat     = false;                      % record_frames.mat (works everywhere; large)
savePng     = false;                      % frames/frame_00001.png ... (for still-image tools)
truthRate   = 24000;                      % samples per second of the saved true edges

if ~exist(outFolder, 'dir'), mkdir(outFolder); end

%% 7. PREVIEW ONE FRAME
source = physics_frame_source(disc, geom, scene);
img = source.read(1);
pMm = geom.pixelSizeUm * 1e-3;
xmm = ((1:scene.frameSize(2)) - (scene.frameSize(2) + 1) / 2) * pMm;
ymm = ((1:scene.frameSize(1)) - (scene.frameSize(1) + 1) / 2) * pMm;

figure('Color', 'w', 'Position', [80 80 1300 420]);
subplot(1, 3, 1);
imagesc(xmm, ymm, img); colormap(gca, gray(256)); axis image; caxis([0 1]);
xlabel('x, along the groove (mm)'); ylabel('y, across the grooves (mm)');
title(sprintf('Frame 1 (%s lighting, %gx)', lightSetup, magnification));
subplot(1, 3, 2);
col = round(scene.frameSize(2) / 2);
plot(ymm * 1e3, img(:, col), 'k.-');
xlabel('y (\mum)'); ylabel('brightness (0-1)'); grid on;
xlim([-300 300]); title('One column across the grooves');
subplot(1, 3, 3); hold on;
[Xs, Ys] = meshgrid(linspace(-0.3, 0.3, 61));
Zs = -max(0.03 - abs(mod(Ys + 0.06, 0.12) - 0.06), 0) * tand(scene.wallDeg);   % schematic grooves
surf(Xs, Ys, Zs * 5, 'EdgeColor', 'none', 'FaceColor', [0.8 0.8 0.8]);
cam = scene.camera / norm(scene.camera) * 0.5;
quiver3(0, 0, 0, cam(1), cam(2), cam(3), 0, 'b', 'LineWidth', 2, 'MaxHeadSize', 0.5);
for i = 1:size(scene.lights, 1)
    l = scene.lights(i, 1:3) / norm(scene.lights(i, 1:3)) * 0.5;
    quiver3(0, 0, 0, l(1), l(2), l(3), 0, 'Color', [0.9 0.6 0], 'LineWidth', 1.5, 'MaxHeadSize', 0.5);
end
axis equal; view(35, 25); grid on;
xlabel('x'); ylabel('y'); zlabel('z');
title('Camera (blue) and light (orange) directions');
drawnow;

%% 8. RENDER AND SAVE THE VIDEO
fprintf('Rendering %d frames into %s\n', scene.numFrames, outFolder);
if saveAvi
    vw = VideoWriter(fullfile(outFolder, 'record.avi'), 'Grayscale AVI');
    vw.FrameRate = 30;
    open(vw);
end
if saveMat, frames = zeros([scene.frameSize, scene.numFrames], 'uint8'); end
if savePng && ~exist(fullfile(outFolder, 'frames'), 'dir'), mkdir(fullfile(outFolder, 'frames')); end
rng(scene.seed);                                       % same noise every run
t0 = tic;
for k = 1:scene.numFrames
    frame8 = uint8(255 * source.read(k));
    if saveAvi, writeVideo(vw, frame8); end
    if saveMat, frames(:, :, k) = frame8; end
    if savePng, imwrite(frame8, fullfile(outFolder, 'frames', sprintf('frame_%05d.png', k))); end
    if mod(k, 100) == 0
        fprintf('  %d of %d frames (%.0f s)\n', k, scene.numFrames, toc(t0));
    end
end
if saveAvi, close(vw); end
if saveMat, save(fullfile(outFolder, 'record_frames.mat'), 'frames', '-v7'); end

%% 9. SAVE THE TRUTH AND THE SETTINGS
% True edges at every playback sample of every groove turn the video shows
samplesPerRev = round(truthRate * 60 / disc.rpm);
rangeMm = scene.frameSize(1) / 2 * pMm + 0.5;
pitchMm = disc.pitchUm * 1e-3;
revsShown = scene.numFrames / geom.framesPerRev;
firstTurn = floor((disc.startRadiusMm - geom.radiusMm - rangeMm) / pitchMm) - 1;
lastTurn  = ceil((disc.startRadiusMm - geom.radiusMm + rangeMm) / pitchMm + revsShown) + 1;
truth.description = ['True groove of a synthetic record. inner/outer = radius (mm) of the ' ...
    'spindle-side and rim-side edge (where each wall meets the land) at unwound playback ' ...
    'angle "angle" (rad, 2*pi per revolution). Recompute anywhere with ' ...
    'synthetic_groove_edges(truth.disc, angle).'];
truth.disc = disc;
truth.disc.leftUmText  = func2str(disc.leftUm);      % readable copies of the music
truth.disc.rightUmText = func2str(disc.rightUm);
if exist('OCTAVE_VERSION', 'builtin')                % Octave cannot save function handles
    truth.disc = rmfield(truth.disc, {'leftUm', 'rightUm'});
end
truth.geom = geom;
truth.scene = scene;
truth.magnification = magnification;
truth.lightSetup = lightSetup;
truth.sampleRate = truthRate;
truth.samplesPerRev = samplesPerRev;
truth.angle = 2*pi * (firstTurn * samplesPerRev + (0:(lastTurn - firstTurn) * samplesPerRev - 1)) / samplesPerRev;
[truth.inner, truth.outer] = synthetic_groove_edges(disc, truth.angle);
truth.inner = single(truth.inner);  truth.outer = single(truth.outer);
truth.angle = single(truth.angle);
truth.created = datestr(now);
save(fullfile(outFolder, 'truth.mat'), 'truth', '-v7');

fid = fopen(fullfile(outFolder, 'settings.txt'), 'w');
fprintf(fid, 'Synthetic record video: %s lighting, %g x\n\n', lightSetup, magnification);
fprintf(fid, 'Video\n');
fprintf(fid, '  frames                 %d, %d x %d pixels (rows x columns)\n', scene.numFrames, scene.frameSize);
fprintf(fid, '  pixel size on record   %.4f um\n', geom.pixelSizeUm);
fprintf(fid, '  frames per revolution  %g\n', geom.framesPerRev);
fprintf(fid, '  radius at image centre %.3f mm\n', geom.radiusMm);
fprintf(fid, '  record centre is       %s in the image\n', geom.spindleDirection);
fprintf(fid, '  groove moves           %s through the image\n', geom.motionDirection);
fprintf(fid, '  rpm                    %.4f\n\n', disc.rpm);
fprintf(fid, 'Groove: width %g um, pitch %g um, 90-degree V (walls %g deg), eccentricity %g um\n', ...
        disc.grooveWidthUm, disc.pitchUm, scene.wallDeg, disc.eccentricityUm);
fprintf(fid, 'Music: left  %s\n       right %s\n\n', func2str(disc.leftUm), func2str(disc.rightUm));
fprintf(fid, 'For the groupmate''s pipeline (groove.defaultConfig):\n');
fprintf(fid, '  cfg.camera.pixelSizeUm      = %.6f;\n', geom.pixelSizeUm);
fprintf(fid, '  cfg.turntable.framesPerRev  = %g;\n', geom.framesPerRev);
fprintf(fid, '  cfg.ring.radiusMm           = %.4f;\n', geom.radiusMm);
fprintf(fid, '  cfg.camera.spindleDirection = ''%s'';\n', geom.spindleDirection);
fprintf(fid, '  cfg.camera.motionDirection  = ''%s'';\n', geom.motionDirection);
fprintf(fid, '  cfg.turntable.playbackDirection = %d;\n', geom.playbackDirection);
fprintf(fid, '  cfg.record.rpm              = %.6f;\n', disc.rpm);
fprintf(fid, '  source = groove.io.videoFrameSource(''%s'');\n', fullfile(outFolder, 'record.avi'));
fclose(fid);
fprintf('Saved video, truth.mat and settings.txt in %s\n', outFolder);
