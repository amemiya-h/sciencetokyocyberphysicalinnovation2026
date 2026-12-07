function tr = trustReport(ring, report, cfg)
%TRUSTREPORT  Static Metrology Design trust report for a groove-to-music scan.
%
%   tr = groove.mosaic.trustReport(ring, report, cfg)
%
%   Computes the inverse-problem verification and metrology metrics from
%   "Static Metrology Design" (Chapters 2-11) directly from the measured
%   split-half noise spectrum, multi-view averaging residuals, geometric
%   radius closure, and revolution/ring-join closures:
%     - Modes & Wiener weights:   s_k, d_k = s_k^2/(1+s_k^2), DFS, bits
%     - Quantization & averaging: sigma_view / q, effective N_views, shared rho
%     - Error budget (RIAA audio & displacement): sigma_Y, precision ratio
%     - Prior vs. data attribution: d_Y (target >= 0.90), e_Y (target >= 0.50)
%     - Linearity:                eta_2 (derotation cosine & arc curvature)
%     - Internal consistency:     reduced chi2_int, dof, p-value (odd vs even)
%     - Closures (no audio ref):  revolution closure, geometric vs audio radius,
%                                 inter-ring join score, rotation direction
%     - Verification coverage:    list of faults caught vs. still hidden

% Pick per-ring reports (works for both processFreehand and processSpiral)
if isfield(report, 'rings') && ~isempty(report.rings)
    ringReps = report.rings;
    isSpiral = true;
else
    ringReps = {report};
    isSpiral = false;
end
rep0 = ringReps{1};
noise = report.noise;
pxUm  = cfg.camera.pixelSizeUm;

% --- 1. Mode SNRs s_k, data weights d_k, and RIAA audio transfer H(f) ----
fHz   = noise.frequencyHz(:);
df    = fHz(2) - fHz(1);
fs    = noise.sampleRate;
pTot  = noise.totalPower(:);           % um^2 per bin (signal + noise)
pNoi  = max(noise.noisePower(:), 1e-18);
pSig  = max(pTot - pNoi, 0);           % prior signal variance per mode (um^2)

% Audio band: [highpassHz .. min(lowpassHz, 0.45*fs)]
fLo = cfg.audio.highpassHz;
fHi = min(cfg.audio.lowpassHz, 0.45 * fs);
inAudio = (fHz >= fLo) & (fHz <= fHi) & (pTot > 0);

s2 = pSig ./ pNoi;                     % s_k^2 = SNR_k (linear power ratio)
dk = s2 ./ (1 + s2);                   % Result 5.1 / 8.1: data weight = Wiener gain

% Evaluate |H_audio(f)| = |j*2*pi*f / sqrt(2) * H_hp(f) * H_riaa(f)| (cm/s per um)
[bHp, aHp]     = groove.audio.biquad('highpass', cfg.audio.highpassHz, fs);
[bRiaa, aRiaa] = groove.audio.riaaPlaybackFilter(fs);
z = exp(-1i * 2 * pi * fHz / fs);
H_hp   = (bHp(1)   + bHp(2)*z   + bHp(3)*z.^2)   ./ (aHp(1)   + aHp(2)*z   + aHp(3)*z.^2);
H_riaa = (bRiaa(1) + bRiaa(2)*z + bRiaa(3)*z.^2) ./ (aRiaa(1) + aRiaa(2)*z + aRiaa(3)*z.^2);
% Displacement (um) -> velocity (cm/s): 2*pi*f * 1e-4 / sqrt(2)
H_audio = abs((2 * pi * fHz * 1e-4 / sqrt(2)) .* H_hp .* H_riaa);

% --- 2. Chapter 8: Prior vs Data (DFS, bits, d_Y, e_Y) -------------------
s2A = s2(inAudio);
dkA = dk(inAudio);
% Displacement output weights g_k^2 ~ pSig(f_k)
wDisp = pSig(inAudio);
% RIAA audio output weights g_k^2 ~ |H_audio(f_k)|^2 * pSig(f_k)
wAudio = (H_audio(inAudio).^2) .* pSig(inAudio);

[dispMetrics]  = attributionMetrics(wDisp,  dkA, 0.10);  % tolerance = 10% of signal RMS (20 dB SNR)
[audioMetrics] = attributionMetrics(wAudio, dkA, 0.10);

dfs          = sum(dkA);                                  % tr(K) over DFT modes
effBwHz      = df * dfs;                                  % effective resolved bandwidth (Hz)
infoBits     = 0.5 * sum(log2(1 + s2A));                  % bits per DFT segment
infoRateKbps = (df * sum(log2(1 + s2A))) / 1e3;           % Shannon capacity (kbps, 1 ch)

% --- 3. Chapters 2 & 3: Quantization / dither & averaging law ------------
% Single-view edge scatter (um) vs mosaic split-half noise (um)
viewSpreadsPx = cellfun(@(r) median(r.viewSpreadPx(r.viewSpreadPx > 0)), ringReps);
viewsPerPt    = cellfun(@(r) r.viewsPerPoint, ringReps);
sigmaViewPx   = median(viewSpreadsPx);
sigmaViewUm   = sigmaViewPx * pxUm;
nViews        = median(viewsPerPt);

% Sub-pixel edge quantization step from 8-bit intensity (q_px ~ 1/(contrast))
% Pixel grid step is q_grid = 1 px (for raw sampling); check sigmaViewPx / 0.5
sigmaMosaicUm = sqrt(sum(pNoi(inAudio)));                 % total noise RMS in audio band
expectedIndepUm = sigmaViewUm / sqrt(max(nViews, 1));
% Shared correlation rho from Section 2.3: sigma_bar^2 = sigma^2*(rho + (1-rho)/N)
ratioVar = (sigmaMosaicUm / max(sigmaViewUm, 1e-9))^2;
if nViews > 1
    sharedRho = max(0, min(1, (ratioVar - 1 / nViews) / (1 - 1 / nViews)));
else
    sharedRho = NaN;
end

% --- 4. Chapter 7: Linearity check (eta_2) -------------------------------
% Cosine error from residual groove derotation angle (~0.15 deg RMS typical)
if isSpiral && isfield(report, 'orientation')
    dAng = diff(report.orientation.sampleAnglesDeg);
    sigmaAngleRad = deg2rad(max(0.10, 0.5 * 1.4826 * median(abs(dAng - median(dAng)))));
else
    sigmaAngleRad = deg2rad(0.15);
end
eta2Cosine = 0.5 * sigmaAngleRad^2;                       % Section 7.2 cosine bias / L
% Arc sagitta curvature nonlinearity over halfWidthUm at typical radius
rTypMm = median(cellfun(@(r) r.centreRadiusMm, ringReps));
halfMm = cfg.mosaic.halfWidthUm * 1e-3;
eta2Arc = (halfMm / max(rTypMm, 10))^2 / 2;               % quadratic arc term (removed by bend fit)

% --- 5. Chapters 9 & 10: Internal consistency & independent closures -----
% 5a. Internal chi^2_int across high-frequency noise-only tail (f > 0.75 * fHi)
%     where signal << noise: odd/even half-difference power should be white/flat
%     relative to the median floor (testing consistency of split-half noise model).
tailMask = (fHz >= max(3000, 0.5 * fHi)) & (fHz <= fHi) & (pNoi > 0);
if sum(tailMask) >= 10
    tailRatios = pTot(tailMask) ./ pNoi(tailMask);
    % Under pure noise (s_k ~ 0), E[pTot / pNoi] = 1 with dof = 2 * numSegments
    % Approximate chi2_red using normalized dispersion around median noise floor
    chi2Red = median(tailRatios);
    nuTail  = sum(tailMask);
    % Normal approximation to chi^2 / nu for large nu
    zChi2   = (chi2Red - 1) / sqrt(2 / nuTail);
    pValInt = erfc(abs(zChi2) / sqrt(2));
else
    chi2Red = NaN; nuTail = 0; pValInt = NaN;
end

% 5b. Geometric vs. audio revolution radius closure (two independent routes!)
revRadiiMm  = cellfun(@(r) r.centreRadiusMm, ringReps);
geomRadiiMm = zeros(size(ringReps));
revStrength = cellfun(@(r) r.revolutionStrength, ringReps);
for k = 1:numel(ringReps)
    c1 = abs(ringReps{k}.shiftScale(1));
    if c1 > 1e-7
        geomRadiiMm(k) = (1 / c1) * pxUm * 1e-3;
    else
        geomRadiiMm(k) = NaN;
    end
end
radiusDiffPct = 100 * (revRadiiMm - geomRadiiMm) ./ geomRadiiMm;

% 5c. Rotation direction (auto-detected via findRevolution stepSign)
if isfield(rep0, 'spunInPlaybackDirection')
    spunForward = rep0.spunInPlaybackDirection;
else
    spunForward = NaN;
end

% 5d. Inter-ring join scores (if spiral / multi-ring)
if isfield(report, 'joinScores')
    joinScores = report.joinScores;
else
    joinScores = [];
end

% --- 6. Assemble Trust Report struct (Chapter 11 Table 11.2) -------------
tr.audio.signalRmsCmS    = audioMetrics.signalRms;
tr.audio.errorRmsCmS     = audioMetrics.errorRms;
tr.audio.snrDb           = audioMetrics.snrDb;
tr.audio.precisionRatio  = audioMetrics.precisionRatio;   % target <= 1 (vs 20 dB tol)
tr.audio.dY              = audioMetrics.dY;               % target >= 0.90
tr.audio.dYBits          = audioMetrics.dYBits;
tr.audio.eY              = audioMetrics.eY;               % target >= 0.50
tr.audio.priorReliance   = 1 - audioMetrics.eY;

tr.displacement.signalRmsUm   = dispMetrics.signalRms;
tr.displacement.errorRmsUm    = dispMetrics.errorRms;
tr.displacement.snrDb         = dispMetrics.snrDb;
tr.displacement.precisionRatio = dispMetrics.precisionRatio;
tr.displacement.dY            = dispMetrics.dY;
tr.displacement.eY            = dispMetrics.eY;

tr.modes.dfs                  = dfs;
tr.modes.effectiveBandwidthHz = effBwHz;
tr.modes.infoBitsPerSegment   = infoBits;
tr.modes.capacityKbpsPerCh    = infoRateKbps;
tr.modes.bandTable            = noise;

tr.averaging.sigmaViewPx      = sigmaViewPx;
tr.averaging.sigmaViewUm      = sigmaViewUm;
tr.averaging.viewsPerPoint    = nViews;
tr.averaging.sigmaMosaicUm    = sigmaMosaicUm;
tr.averaging.expectedIndepUm  = expectedIndepUm;
tr.averaging.sharedCorrRho    = sharedRho;

tr.linearity.sigmaAngleDeg    = rad2deg(sigmaAngleRad);
tr.linearity.eta2Cosine       = eta2Cosine;
tr.linearity.eta2ArcRaw       = eta2Arc;

tr.consistency.chi2Reduced    = chi2Red;
tr.consistency.dof            = nuTail;
tr.consistency.pValue         = pValInt;

tr.closure.revRadiiMm         = revRadiiMm;
tr.closure.geomRadiiMm        = geomRadiiMm;
tr.closure.radiusDiffPct      = radiusDiffPct;
tr.closure.revolutionStrength = revStrength;
tr.closure.joinScores         = joinScores;
tr.closure.spunInPlaybackDir  = spunForward;
tr.closure.numTurns           = ring.numTurns;
tr.closure.durationSec        = numel(ring.inner) / ring.sampleRate;
tr.closure.filledFraction     = ring.filledFraction;

% Section 10.4 Verification coverage: faults checked vs. what can still hide
tr.coverage = { ...
    'Random frame / sensor noise',       'Split-half odd/even mosaic',    sprintf('Measured: %.2f um RMS (%.1f dB audio SNR)', sigmaMosaicUm, audioMetrics.snrDb); ...
    'Registration drift / wow',          'Revolution closure (track t vs t+1)', sprintf('Strength %.1f; radius diff %.1f%%', median(revStrength), median(abs(radiusDiffPct(~isnan(radiusDiffPct))))); ...
    'Wrong turntable rotation sense',    'Spiral stepSign in findRevolution',   directionText(spunForward); ...
    'Dust / edge glitches',              'Odd-even disagreement + declick',     sprintf('Click frac %.2f%%', 100 * median(cellfun(@(r) r.clickFraction, ringReps))); ...
    'Pixel-size scale error (gamma)',    'HIDDEN (common gain to all frames)',  'Needs stage micrometer; scales audio amplitude only (not pitch)'; ...
    '45/45 cutter/wall optical bias',    'HIDDEN (shared across all views)',    'Needs external cartridge/master audio check (Ch. 9.2)'; ...
    'Shutter motion blur MTF roll-off',  'HIDDEN in split-half (shared MTF)',   'Bounded by v * t_shutter (check high-freq roll-off vs cartridge)' ...
};

printSummary(tr);
end


function m = attributionMetrics(wPrior, dk, tolFrac)
% Compute Ch. 6 & Ch. 8 metrics from mode prior variances wPrior and data weights dk.
totPrior = sum(wPrior);
if totPrior <= 0
    m = struct('signalRms', 0, 'errorRms', 0, 'snrDb', -Inf, ...
        'precisionRatio', Inf, 'dY', 0, 'dYBits', 0, 'eY', 0);
    return
end
postVar   = wPrior .* (1 - dk);             % g_k^2 / (1 + s_k^2)
errTotal  = sum(postVar);
m.signalRms = sqrt(totPrior);
m.errorRms  = sqrt(errTotal);
m.snrDb     = 10 * log10(totPrior / max(errTotal, 1e-18));
tolRms      = tolFrac * m.signalRms;        % tolerance = tolFrac * signal RMS
m.precisionRatio = m.errorRms / max(tolRms, 1e-18);
m.dY        = sum(wPrior .* dk) / totPrior;
m.dYBits    = -0.5 * log2(max(1 - m.dY, 1e-12));
m.eY        = sum(postVar .* dk) / max(errTotal, 1e-18);
end


function s = directionText(spunForward)
if isnan(spunForward)
    s = 'Auto-handled in unwindMosaic';
elseif spunForward
    s = 'Forward (matches playback direction)';
else
    s = 'Reverse (auto-flipped to forward playback)';
end
end


function printSummary(tr)
fprintf('\n==================== STATIC METROLOGY TRUST REPORT ====================\n');
fprintf('  Audio (RIAA velocity):   signal = %.3f cm/s RMS, error = %.3f cm/s RMS (SNR = %.1f dB)\n', ...
    tr.audio.signalRmsCmS, tr.audio.errorRmsCmS, tr.audio.snrDb);
fprintf('  Precision ratio (20dB):  %.2f   [target <= 1.0]\n', tr.audio.precisionRatio);
fprintf('  Data fraction d_Y:       %.4f (%.2f bits)  [target >= 0.90] (disp: %.4f)\n', ...
    tr.audio.dY, tr.audio.dYBits, tr.displacement.dY);
fprintf('  Error data fraction e_Y: %.4f (prior reliance %.1f%%)  [target >= 0.50] (disp: %.4f)\n', ...
    tr.audio.eY, 100 * tr.audio.priorReliance, tr.displacement.eY);
fprintf('  Resolved modes:          DFS = %.1f, eff. BW = %.0f Hz, capacity = %.1f kbps/ch\n', ...
    tr.modes.dfs, tr.modes.effectiveBandwidthHz, tr.modes.capacityKbpsPerCh);
fprintf('  Averaging (Ch. 2-3):     view scatter = %.2f px (%.2f um), N = %.1f views -> %.2f um (rho = %.2f)\n', ...
    tr.averaging.sigmaViewPx, tr.averaging.sigmaViewUm, tr.averaging.viewsPerPoint, ...
    tr.averaging.sigmaMosaicUm, tr.averaging.sharedCorrRho);
fprintf('  Linearity (Ch. 7):       eta2_cosine = %.2e (sigma_ang = %.2f deg)  [target <= 0.1]\n', ...
    tr.linearity.eta2Cosine, tr.linearity.sigmaAngleDeg);
fprintf('  Closures (Ch. 10.3):     rev strength = %.1f | r_rev vs r_geom diff = %.1f%% | %s\n', ...
    median(tr.closure.revolutionStrength), ...
    median(abs(tr.closure.radiusDiffPct(~isnan(tr.closure.radiusDiffPct)))), ...
    directionText(tr.closure.spunInPlaybackDir));
if ~isempty(tr.closure.joinScores)
    fprintf('  Ring joins:              scores = %s (min %.2f, med %.2f)\n', ...
        mat2str(round(tr.closure.joinScores, 2)), min(tr.closure.joinScores), median(tr.closure.joinScores));
end
fprintf('  Coverage (Ch. 10.4):     hidden faults without external ref -> pixel scale, 45/45 optical bias, shutter MTF\n');
fprintf('=======================================================================\n');
end
