function orient = estimateOrientation(source, cfg)
%ESTIMATEORIENTATION  Track groove orientation and motion across a spiral scan.
%
%   orient = groove.mosaic.estimateOrientation(source, cfg)
%
%   For pivoting-arm spiral scans (e.g. CPI-TT-005 PLAY mode) where the
%   grooves rotate across the camera image as the radial arm swings from
%   rim to label. Samples the video at cfg.spiral.sampleStride, measures
%   the groove normal angle by 2D FFT, unwraps and smooths it across all
%   frames, measures tangential travel per frame, and trims stationary
%   lead-in / lead-out frames.
%
%   orient fields
%     anglesDeg       1 x numFrames smooth normal angle pointing toward the
%                     outer rim (deg from +x image axis, downward y)
%     motionSign      +1 if disc moves along (-sin(a), cos(a)), -1 opposite
%     tangPxPerFrame  1 x numFrames smoothed unsigned tangential shift (px/f)
%     cumTangPx       1 x numFrames cumulative tangential travel (px)
%     activeRange     [firstFrame, lastFrame] of active disc motion
%     sampleFrames    frame indices actually sampled
%     sampleAnglesDeg raw measured normal angles at sampleFrames
%     samplePitchPx   measured groove pitch at sampleFrames (px)
%     sampleTangPx    signed tangential shift at sampleFrames (px/f)

N = source.numFrames;
H = source.frameSize(1);
W = source.frameSize(2);
stride = max(1, round(cfg.spiral.sampleStride));
samples = 1:stride:max(1, N - 1);
if samples(end) < N - 1
    samples(end + 1) = N - 1;
end
M = numel(samples);

% 2D FFT mask for valid groove spatial frequencies in central square patch
sz = min([H, W, 400]);
sz = 2 * floor(sz / 2);
cy = round(H / 2);
cx = round(W / 2);
ry = (cy - sz/2 + 1):(cy + sz/2);
rx = (cx - sz/2 + 1):(cx + sz/2);
winSz   = hann1d(sz) * hann1d(sz).';
winFull = hann1d(H)  * hann1d(W).';

[xx, yy] = meshgrid(-sz/2:sz/2 - 1, -sz/2:sz/2 - 1);
rr = hypot(xx, yy);
fMin = max(4, sz * cfg.camera.pixelSizeUm / cfg.spiral.maxPitchUm);
fMax = min(sz / 2 - 4, sz * cfg.camera.pixelSizeUm / cfg.spiral.minPitchUm);
fMask = (rr >= fMin) & (rr <= fMax) & ((xx > 0) | ((xx == 0) & (yy > 0)));

rawAng   = nan(1, M);
rawPitch = nan(1, M);
rawTang  = zeros(1, M);
rawDiff  = zeros(1, M);

fprintf('Tracking groove orientation across %d samples (%d frames)...\n', M, N);
for i = 1:M
    k = samples(i);
    if mod(i, 40) == 0
        fprintf('  orientation sample %d of %d (frame %d)\n', i, M, k);
    end
    f1 = source.read(k);
    f2 = source.read(k + 1);
    rawDiff(i) = mean(abs(f2(:) - f1(:)));

    % Dominant groove normal angle (modulo 180 deg) via 2D FFT
    patch = f1(ry, rx);
    patch = patch - mean(patch(:));
    F = abs(fftshift(fft2(patch .* winSz)));
    Fm = F .* fMask;
    [pkVal, imax] = max(Fm(:));
    if pkVal > 0
        [iy, ix] = ind2sub(size(Fm), imax);
        ywin = max(1, iy - 2):min(sz, iy + 2);
        xwin = max(1, ix - 2):min(sz, ix + 2);
        sub = Fm(ywin, xwin);
        fx = sum(sum(sub .* xx(ywin, xwin))) / sum(sub(:));
        fy = sum(sum(sub .* yy(ywin, xwin))) / sum(sub(:));
        rawAng(i)   = atan2d(fy, fx);
        rawPitch(i) = sz / max(hypot(fx, fy), 1e-6);
    end

    % Consecutive-frame shift via 2D phase correlation
    fa = fft2((f1 - mean(f1(:))) .* winFull);
    fb = fft2((f2 - mean(f2(:))) .* winFull);
    R = conj(fa) .* fb;
    R = R ./ (abs(R) + 1e-9);
    cc = real(ifft2(R));
    [~, pmax] = max(cc(:));
    [dy, dx] = ind2sub(size(cc), pmax);
    dy = dy - 1; dx = dx - 1;
    if dy >= H / 2, dy = dy - H; end
    if dx >= W / 2, dx = dx - W; end
    if ~isnan(rawAng(i))
        ar = deg2rad(rawAng(i));
        rawTang(i) = -dx * sin(ar) + dy * cos(ar);
    end
end

% Unwrap modulo 180 deg continuously across the scan
valid = ~isnan(rawAng);
if ~any(valid)
    error('groove:mosaic:noOrientation', 'Could not detect groove orientation in any sampled frame.');
end
angRad = deg2rad(rawAng(valid));
angUnwrapped = unwrap(2 * angRad) * (180 / (2 * pi));
angInterp = interp1(samples(valid), angUnwrapped, samples, 'linear', 'extrap');

% Disambiguate 180-deg normal direction using initial spindle side:
% normal n points FROM spindle TOWARD outer rim.
targetNormalDeg = expectedOuterNormalDeg(cfg.camera.spindleDirection);
delta = mod((angInterp(1) - targetNormalDeg) + 90, 180) - 90;
shift180 = round((targetNormalDeg + delta - angInterp(1)) / 180) * 180;
angInterp = angInterp + shift180;

% Robust 5-sample median smoothing (pure MATLAB, no toolbox)
angSmooth = runningMedian(angInterp, 5);
anglesDeg = interp1(samples, angSmooth, 1:N, 'pchip', 'extrap');

% Project rawTang consistently onto the unwrapped normal angle
for i = 1:M
    if ~isnan(rawAng(i))
        flip = cosd(angSmooth(i) - rawAng(i)) < 0;
        if flip
            rawTang(i) = -rawTang(i);
        end
    end
end

% Active motion detection: frames where tangential shift is clearly non-zero
absTang = abs(rawTang);
peakShift = median(absTang(absTang > 3));
if isempty(peakShift) || isnan(peakShift)
    activeMask = absTang >= 2;
else
    activeMask = absTang >= max(2.0, 0.15 * peakShift);
end
activeIdx = find(activeMask);
if isempty(activeIdx)
    firstActive = 1;
    lastActive  = N;
    motionSign  = 1;
else
    % Refine start/end frame inside the boundary stride intervals
    firstSample = samples(activeIdx(1));
    lastSample  = samples(activeIdx(end));
    firstActive = refineBoundary(source, max(1, firstSample - stride), firstSample, true);
    lastActive  = refineBoundary(source, lastSample, min(N, lastSample + stride), false);
    motionSign  = sign(median(rawTang(activeIdx)));
    if motionSign == 0, motionSign = 1; end
end

% Smooth tangential speed curve (unsigned px/frame)
tangSmooth = runningMedian(abs(rawTang), 5);
tangPxPerFrame = max(0, interp1(samples, tangSmooth, 1:N, 'pchip', 'extrap'));
tangPxPerFrame(1:max(0, firstActive - 1)) = 0;
tangPxPerFrame(min(N + 1, lastActive + 1):N) = 0;
cumTangPx = [0, cumsum(tangPxPerFrame(1:end-1))];

orient.anglesDeg       = anglesDeg;
orient.motionSign      = motionSign;
orient.tangPxPerFrame  = tangPxPerFrame;
orient.cumTangPx       = cumTangPx;
orient.activeRange     = [firstActive, lastActive];
orient.sampleFrames    = samples;
orient.sampleAnglesDeg = angSmooth;
orient.samplePitchPx   = rawPitch;
orient.sampleTangPx    = rawTang;

fprintf('  orientation: %.1f deg -> %.1f deg | active frames %d..%d (%.0f px total travel)\n', ...
    anglesDeg(firstActive), anglesDeg(lastActive), firstActive, lastActive, cumTangPx(lastActive));
end


function deg = expectedOuterNormalDeg(spindleDirection)
% Direction of the outer rim relative to the image centre (deg from +x, +y down).
switch lower(char(spindleDirection))
    case 'left',  deg = 0;
    case 'right', deg = 180;
    case 'down',  deg = -90;
    case 'up',    deg = 90;
    otherwise
        error('groove:mosaic:badSpindleDirection', ...
            'Unknown spindleDirection "%s" (use left, right, down, or up).', char(spindleDirection));
end
end


function kEdge = refineBoundary(source, kLo, kHi, findStart)
% Locate the first (or last) moving frame inside [kLo, kHi] by frame diff.
if kHi - kLo < 3
    if findStart, kEdge = kLo; else, kEdge = kHi; end
    return
end
step = max(1, floor((kHi - kLo) / 15));
ks = kLo:step:(kHi - 1);
diffs = zeros(size(ks));
for i = 1:numel(ks)
    f1 = source.read(ks(i));
    f2 = source.read(ks(i) + 1);
    diffs(i) = mean(abs(f2(:) - f1(:)));
end
thr = 0.5 * (min(diffs) + max(diffs));
if findStart
    idx = find(diffs >= thr, 1, 'first');
    if isempty(idx), kEdge = kLo; else, kEdge = ks(idx); end
else
    idx = find(diffs >= thr, 1, 'last');
    if isempty(idx), kEdge = kHi; else, kEdge = ks(idx); end
end
end


function y = runningMedian(x, win)
n = numel(x);
half = floor(win / 2);
y = zeros(size(x));
for i = 1:n
    lo = max(1, i - half);
    hi = min(n, i + half);
    y(i) = median(x(lo:hi));
end
end


function w = hann1d(n)
w = 0.5 - 0.5 * cos(2 * pi * (0:n - 1).' / (n - 1));
end
