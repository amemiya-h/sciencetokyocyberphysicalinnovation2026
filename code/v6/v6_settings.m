function s = v6_settings(cfg)
%V6_SETTINGS  Settings for the v6 (v5-style) edge detector.
%   s = v6_settings(cfg)
%   Lengths in micrometres; cfg is the original groove.defaultConfig()
%   struct, from which the pixel size and the width limits are taken, so
%   both pipelines are judged by the same groove-width rules.
%
%   v6 keeps everything in the original pipeline except how the groove
%   edges are found. Their detector puts an edge where the brightness
%   crosses a halfway level. v6 uses the v5 method instead:
%     - Gaussian smoothing across the groove only               [v5 U1]
%     - edge = peak of the brightness gradient, sub-pixel by a
%       parabola through the peak and its two neighbours        [v5 U2]
%     - brightness direction: a groove's first edge goes bright
%       to dark, its second dark to bright                      [v5 U2]
%     - weak edges ignored (strength gate)                      [v5 U3]
%     - each edge pair scored on strength and on closeness to the
%       expected width                                          [v5 pair score]
%     - after tracking, a sudden width change (dust on one edge)
%       is rejected against the groove's own running width     [v5 U3]

s.pixelUm = cfg.camera.pixelSizeUm;
s.expectedWidthUm = [];          % [] = measured from the data (median width)
s.minWidthUm = cfg.detect.minWidthUm;
s.maxWidthUm = cfg.detect.maxWidthUm;
s.profileSmoothUm = [];          % Gaussian sigma across the groove (um);
                                 % [] = 1.25 pixels (tested best on the simulator)
s.subPixel = 'gaussian';         % 'parabola' (v5) or 'gaussian' (parabola
                                 % through log|gradient|; less pixel bias)
s.minStrengthRatio = 0.3;        % weakest edge kept, x typical edge strength
s.pairLookAhead = 3;             % edges after a falling edge tried as its partner
s.maxWidthChangeUm = [];         % [] = max(4 um, 2 pixels)
s.widthWindowUm = 60;            % groove length over which the running width
                                 % is taken (v5: 25 rows of 0.8 um = 20 um). Kept
                                 % short: music changes the width too (the
                                 % vertical, L - R, part of a stereo groove)
s.tikhonovFMax = 30000;          % Hz; Tikhonov on the final edges, with
                                 % alpha from this cut-off; [] or Inf = off.
                                 % Skipped when above half the sample rate.

if isempty(s.profileSmoothUm)
    s.profileSmoothUm = 1.25 * s.pixelUm;
end
if isempty(s.maxWidthChangeUm)
    s.maxWidthChangeUm = max(4, 2 * s.pixelUm);
end
end
