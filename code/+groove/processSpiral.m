function [side, report] = processSpiral(videoFileOrSource, cfg)
%PROCESSSPIRAL  Continuous inward-spiral microscope video -> one continuous groove.
%
%   [side, report] = groove.processSpiral(videoFile, cfg)
%   [side, report] = groove.processSpiral(source, cfg)
%
%   For continuous-spiral scans filmed on a pivoting-arm turntable rig
%   (such as CPI-TT-005 PLAY mode), where the whole side is recorded in one
%   video while both disc angle and radius move continuously and the groove
%   orientation rotates across the camera frame.
%
%   Pipeline:
%     1. Estimate groove orientation angle(k), motion direction, and active
%        frame range across the video (groove.mosaic.estimateOrientation).
%     2. Derotate frames on the fly so grooves are horizontal, spindle down,
%        motion rightward (groove.io.derotatedFrameSource).
%     3. Slide overlapping ~1.4-revolution "virtual ring" windows along the
%        spiral, extracting each frame's groove edges only once via a
%        sliding edge buffer (low memory even on 15,000+ frame videos).
%     4. Register each virtual ring at constant physical radius, build its
%        mosaic, close the revolution, unwind, resample to cfg.audio.sampleRate,
%        and splice overlapping rings with groove.track.joinRings.
%
%   Set cfg.camera.spindleDirection to the spindle's side in the FIRST frame
%   ('left', 'right', 'down', or 'up'). Set cfg.spiral.frameRange = [a, b]
%   to test on a subset of frames before running the full side.
%
%   Continue with groove.audio.edgesToAudio(side, cfg) and
%   groove.track.groovePosition(side, cfg).

if ischar(videoFileOrSource) || isstring(videoFileOrSource)
    rawSource = groove.io.videoFrameSource(char(videoFileOrSource));
else
    rawSource = videoFileOrSource;
end

% --- 1. Orientation & active range (cached next to cfg.run.edgeCache) -----
orientCache = '';
if ~isempty(cfg.run.edgeCache)
    [cacheDir, cacheStem] = fileparts(cfg.run.edgeCache);
    orientCache = fullfile(cacheDir, [cacheStem '_orientation.mat']);
end
orientKey.numFrames  = rawSource.numFrames;
orientKey.frameSize  = rawSource.frameSize;
orientKey.pixelSizeUm = cfg.camera.pixelSizeUm;
orientKey.spindleDirection = cfg.camera.spindleDirection;
orientKey.minPitchUm   = cfg.spiral.minPitchUm;
orientKey.maxPitchUm   = cfg.spiral.maxPitchUm;
orientKey.sampleStride = cfg.spiral.sampleStride;

tTotal = tic;
orient = [];
if ~isempty(orientCache) && exist(orientCache, 'file') == 2
    loaded = load(orientCache);
    if isfield(loaded, 'orientKey') && isequal(loaded.orientKey, orientKey)
        fprintf('Loading orientation track from %s\n', orientCache);
        orient = loaded.orient;
    end
    clear loaded
end
if isempty(orient)
    orient = groove.mosaic.estimateOrientation(rawSource, cfg);
    if ~isempty(orientCache)
        save(orientCache, 'orient', 'orientKey');
    end
end

% --- 2. Derotated frame source -------------------------------------------
outSize = cfg.spiral.outSize;
if isempty(outSize)
    H = rawSource.frameSize(1);
    W = rawSource.frameSize(2);
    outSize = [round(0.95 * max(H, W)), round(0.90 * min(H, W))];
end
derotSource = groove.io.derotatedFrameSource(rawSource, orient.anglesDeg, outSize, orient.motionSign);

if ~isempty(cfg.spiral.frameRange)
    firstFrame = max(1, round(cfg.spiral.frameRange(1)));
    lastFrame  = min(rawSource.numFrames, round(cfg.spiral.frameRange(2)));
else
    firstFrame = orient.activeRange(1);
    lastFrame  = orient.activeRange(2);
end

ringCfg = cfg;
ringCfg.frameHeight             = derotSource.frameSize(1);
ringCfg.camera.spindleDirection = 'down';
ringCfg.camera.motionDirection  = 'right';
ringCfg.mosaic.spiralMode       = true;
ringCfg.mosaic.maxRadialGrooves = max(2, cfg.mosaic.maxRadialGrooves);
ringCfg.join.searchTurns        = Inf;

% Initial circumference estimate (pixels) based on position within active scan
pxUm    = cfg.camera.pixelSizeUm;
actSpan = max(1, orient.activeRange(2) - orient.activeRange(1));
frac0   = min(max((firstFrame - orient.activeRange(1)) / actSpan, 0), 1);
estRmm  = cfg.spiral.startRadiusMm + frac0 * (cfg.spiral.endRadiusMm - cfg.spiral.startRadiusMm);
estPeriodPx = 2 * pi * (estRmm * 1e3) / pxUm;
minPhysPeriod = 2 * pi * (40e3)  / pxUm;    % physical LP lower bound (r = 40 mm)
maxPhysPeriod = 2 * pi * (160e3) / pxUm;    % physical LP upper bound (r = 160 mm)

% --- 3. Slide virtual ring windows along the spiral ----------------------
% Sliding buffer holds edges only for [bufStart .. bufEnd] so each frame
% is extracted at most once while keeping RAM bounded.
bufStart = 1;
bufEnd   = 0;
bufEdges = {};

side = [];
ringReports  = {};
windowFrames = zeros(0, 2);
joinScores   = [];
lockedStepSign = 0;
prevMeasuredPeriod = [];
cumTang      = orient.cumTangPx;
tangScale    = 1.00;    % actual registered shift / coarse phase-corr shift (auto-calibrated)

fStart = firstFrame;
wIdx   = 0;
while fStart < lastFrame
    targetTravel = (cfg.spiral.windowRevs * estPeriodPx) / tangScale;
    remTravel    = (cumTang(lastFrame) - cumTang(fStart)) * tangScale;
    if remTravel < 1.15 * estPeriodPx
        if wIdx >= 1
            break
        end
        fEnd = lastFrame;
    else
        rel = find(cumTang(fStart:lastFrame) - cumTang(fStart) >= targetTravel, 1, 'first');
        if isempty(rel)
            fEnd = lastFrame;
        else
            fEnd = fStart + rel - 1;
        end
    end

    wIdx = wIdx + 1;
    fprintf('\n=== Spiral ring %d: frames %d..%d (%d frames, est period %.0f px) ===\n', ...
        wIdx, fStart, fEnd, fEnd - fStart + 1, estPeriodPx);

    % Update sliding edge buffer (extract only newly needed frames)
    [bufEdges, bufStart, bufEnd, edgeSec] = fillEdgeBuffer( ...
        bufEdges, bufStart, bufEnd, fStart, fEnd, derotSource, ringCfg);

    % Register and verify the window actually spans >= 1.25 true revolutions
    % using the geometric circumference P_geom = 2*pi / |c1| from shift scale.
    winEdges = bufEdges(1:(fEnd - fStart + 1));
    tReg = tic;
    fprintf('Registering %d frames\n', numel(winEdges));
    reg = groove.mosaic.registerFrames(winEdges, ringCfg);
    regSec = toc(tReg);

    actualSpan = reg.position(end) - reg.position(1);
    c1 = abs(reg.scaleCoefficients(1));
    if c1 > 1e-6
        pGeom = min(max(2 * pi / c1, minPhysPeriod), maxPhysPeriod);
    else
        pGeom = estPeriodPx;
    end
    rawTravel = max(1, cumTang(fEnd) - cumTang(fStart));
    tangScale = min(max(actualSpan / rawTravel, 0.4), 1.5);

    if actualSpan < 1.25 * pGeom && fEnd < lastFrame
        pxPerFrame = max(5, actualSpan / max(1, fEnd - fStart));
        needFrames = ceil((cfg.spiral.windowRevs * pGeom - actualSpan) / pxPerFrame);
        fEndNew = min(lastFrame, fEnd + max(50, needFrames));
        if fEndNew > fEnd
            fprintf('  Span %.0f px < 1.25 * geom period %.0f px (r~%.1f mm); extending to frame %d...\n', ...
                actualSpan, pGeom, pGeom / (2*pi) * pxUm * 1e-3, fEndNew);
            fEnd = fEndNew;
            [bufEdges, bufStart, bufEnd, extraSec] = fillEdgeBuffer( ...
                bufEdges, bufStart, bufEnd, fStart, fEnd, derotSource, ringCfg);
            edgeSec = edgeSec + extraSec;
            winEdges = bufEdges(1:(fEnd - fStart + 1));
            tReg = tic;
            fprintf('Registering %d frames\n', numel(winEdges));
            reg = groove.mosaic.registerFrames(winEdges, ringCfg);
            regSec = regSec + toc(tReg);
            actualSpan = reg.position(end) - reg.position(1);
            c1 = abs(reg.scaleCoefficients(1));
            if c1 > 1e-6
                pGeom = min(max(2 * pi / c1, minPhysPeriod), maxPhysPeriod);
            end
            rawTravel = max(1, cumTang(fEnd) - cumTang(fStart));
            tangScale = min(max(actualSpan / rawTravel, 0.4), 1.5);
        end
    end

    % Verify spindle side from shift gradient sign (spindle='down' -> c1 < 0)
    if wIdx == 1 && reg.scaleCoefficients(1) > 1e-6
        warning('groove:spiral:spindleSide', ...
            'Row shift grows toward the bottom (c1 = +%.2e); cfg.camera.spindleDirection may be inverted 180 deg.', ...
            reg.scaleCoefficients(1));
    end

    % Constrain revolution search tightly around the geometric circumference
    % (true rev/pGeom is ~0.93-0.98) so a quiet passage cannot lock onto a
    % low sub-harmonic and starve subsequent windows.
    winCfg = ringCfg;
    pLo = max(minPhysPeriod, 0.89 * pGeom);
    pHi = min(maxPhysPeriod, 1.03 * pGeom);
    if ~isempty(prevMeasuredPeriod)
        pHi = min(pHi, 1.02 * prevMeasuredPeriod);
    end
    if pHi <= pLo
        pLo = max(minPhysPeriod, 0.85 * pGeom);
        pHi = min(maxPhysPeriod, 1.08 * pGeom);
    end
    winCfg.mosaic.periodRange = [pLo, pHi];
    if lockedStepSign ~= 0
        winCfg.mosaic.lockStepSign = lockedStepSign;
    end

    try
        [ring, rep] = groove.mosaic.fromEdges(winEdges, winCfg, reg);
    catch err
        if wIdx >= 2 && (strcmp(err.identifier, 'groove:mosaic:noOverlap') || ...
                         strcmp(err.identifier, 'groove:mosaic:noCompleteTurn'))
            fprintf('  Stopping at frame %d (%s).\n', fEnd, err.message);
            break
        end
        rethrow(err);
    end
    rep.timing.edgeSeconds     = edgeSec;
    rep.timing.registerSeconds = regSec;

    if lockedStepSign == 0 && rep.revolutionStrength >= 10
        lockedStepSign = rep.stepSign;
    end
    if rep.revolutionStrength >= 8
        prevMeasuredPeriod = rep.revolutionBins;
    end

    dirStr = 'forward';
    if ~rep.spunInPlaybackDirection
        dirStr = 'reverse -> auto-flipped';
    end
    fprintf('  Ring %d: %d turns, r=%.1f mm, rev=%.0f px (geom %.0f, strength %.1f, %s), %.1f s audio [edges %.0fs, reg %.0fs, mos %.0fs]\n', ...
        wIdx, ring.numTurns, rep.centreRadiusMm, rep.revolutionBins, ...
        pGeom, rep.revolutionStrength, dirStr, numel(ring.inner) / ring.sampleRate, ...
        rep.timing.edgeSeconds, rep.timing.registerSeconds, rep.timing.mosaicSeconds);

    ring = groove.track.resampleRing(ring, cfg.audio.sampleRate, winCfg);
    if isempty(side)
        side = ring;
        prevRingTurns = ring.numTurns;
    else
        % Restrict join search to the tail of side (the last ring's turns)
        % so a quiet overlap can never jump backward and erase earlier rings.
        perRev = side.samplesPerRev;
        tailSamples = min(numel(side.inner), round((prevRingTurns + 5) * perRev));
        headEnd = numel(side.inner) - tailSamples;
        if headEnd > 0
            tailSide = side;
            tailSide.inner = side.inner(headEnd + 1:end);
            tailSide.outer = side.outer(headEnd + 1:end);
            if isfield(side, 'bridged')
                tailSide.bridged = side.bridged(headEnd + 1:end);
            end
            tailSide.numTurns = numel(tailSide.inner) / perRev;
            [joinedTail, jScore] = groove.track.joinRings(tailSide, ring, winCfg);
            side.inner = [side.inner(1:headEnd), joinedTail.inner];
            side.outer = [side.outer(1:headEnd), joinedTail.outer];
            if isfield(side, 'bridged') && isfield(joinedTail, 'bridged')
                side.bridged = [side.bridged(1:headEnd), joinedTail.bridged];
            end
            side.numTurns = numel(side.inner) / perRev;
        else
            [side, jScore] = groove.track.joinRings(side, ring, winCfg);
        end
        prevRingTurns = ring.numTurns;
        joinScores(end + 1) = jScore; %#ok<AGROW>
        fprintf('  Joined ring %d -> total %.1f turns (join score %.3f)\n', wIdx, side.numTurns, jScore);
    end
    ringReports{wIdx}      = rep; %#ok<AGROW>
    windowFrames(wIdx, :)  = [fStart, fEnd]; %#ok<AGROW>

    if fEnd >= lastFrame
        break
    end

    % Advance fStart by stepRevs of the ACTUAL registered position along this ring
    measuredPeriod = rep.revolutionBins;
    if rep.revolutionStrength < 8
        measuredPeriod = 0.955 * pGeom;    % don't let one weak ring shrink the next window
    end
    stepBins = cfg.spiral.stepRevs * measuredPeriod;
    nextRel  = find(reg.position >= stepBins, 1, 'first');
    if isempty(nextRel) || nextRel <= 1
        break
    end
    fStart = fStart + nextRel - 1;
    % Estimate next circumference smoothly from measured period & radial slip
    radPerRevPx = abs(sum(rep.radialSlipPx)) / max(rep.revolutionsFilmed, 0.5);
    estPeriodPx = max(minPhysPeriod, measuredPeriod - 2 * pi * cfg.spiral.stepRevs * radPerRevPx);
end

if isempty(side)
    error('groove:spiral:noRings', 'No complete groove turns were recovered from the spiral scan.');
end

report.orientation  = orient;
report.outSize      = outSize;
report.windowFrames = windowFrames;
report.rings        = ringReports;
report.joinScores   = joinScores;
report.noise        = ringReports{1}.noise;   % representative noise profile for edgesToAudio
report.totalSeconds = toc(tTotal);
report.trust        = groove.mosaic.trustReport(side, report, ringCfg);
fprintf('\nSpiral complete: %d virtual rings, %.1f total turns, %.1f s of audio (%.0f s elapsed)\n', ...
    numel(ringReports), side.numTurns, numel(side.inner) / side.sampleRate, report.totalSeconds);
end


function [bufEdges, bufStart, bufEnd, edgeSec] = fillEdgeBuffer( ...
    bufEdges, bufStart, bufEnd, fStart, fEnd, derotSource, ringCfg)
% Keep overlapping frames already in [bufStart..bufEnd], drop older frames,
% and extract only the newly required tail frames.
t0 = tic;
if bufEnd >= fStart && bufStart <= fStart
    keepFrom = fStart - bufStart + 1;
    bufEdges = bufEdges(keepFrom:end);
    bufStart = fStart;
else
    bufEdges = {};
    bufStart = fStart;
    bufEnd   = fStart - 1;
end

if bufEnd < fEnd
    newFrames = (bufEnd + 1):fEnd;
    fprintf('  Extracting edges for %d new frames (%d..%d)...\n', ...
        numel(newFrames), newFrames(1), newFrames(end));
    subSrc   = groove.io.subsetFrameSource(derotSource, newFrames);
    newEdges = groove.mosaic.extractAllEdges(subSrc, ringCfg);
    bufEdges = [bufEdges, newEdges];
    bufEnd   = fEnd;
end
edgeSec = toc(t0);
end
