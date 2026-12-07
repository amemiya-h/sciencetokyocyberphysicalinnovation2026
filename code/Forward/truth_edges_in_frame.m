function t = truth_edges_in_frame(truth, k)
%TRUTH_EDGES_IN_FRAME  Where the true groove edges are in video frame k.
%   t = truth_edges_in_frame(truth, k)
%
%   truth  the struct saved by forward_model_physics (load the truth file)
%   k      frame number (1 = first frame)
%   t.top, t.bottom  image row of each groove's upper and lower edge at every
%                    image column (numGrooves x numColumns, sub-pixel, rows
%                    counted from 1 at the top, as in MATLAB images)
%   t.turn           which turn of the spiral each row of t.top belongs to
%   t.unwoundAngle   unwound playback angle of each groove at each column
%
%   Use it to score a single-frame edge tracker (e.g. v5 on still frames)
%   directly in pixels. Grooves cut off by the top or bottom of the frame
%   are left out.

g = truth.geom;  sc = truth.scene;  disc = truth.disc;
if ~isfield(disc, 'leftUm'), disc.leftUm = str2func(disc.leftUmText); end
if ~isfield(disc, 'rightUm'), disc.rightUm = str2func(disc.rightUmText); end
H = sc.frameSize(1);  W = sc.frameSize(2);
pMm = g.pixelSizeUm * 1e-3;
rowSign = 1 - 2 * strcmpi(g.spindleDirection, 'down');
motionSign = 2 * strcmpi(g.motionDirection, 'right') - 1;
turnSign = 2 * g.playbackDirection - 1;
frameAngle = 2 * pi / g.framesPerRev;
across = ((1:W) - (W + 1) / 2) * pMm;                  % mm, per column
rowCentre = (H + 1) / 2;

% Turns that can be in the frame: by the radius range of the rows
rMin = g.radiusMm - H / 2 * pMm - 0.3;
rMax = sqrt((g.radiusMm + H / 2 * pMm + 0.3)^2 + max(abs(across))^2);
pitchMm = disc.pitchUm * 1e-3;
base0 = sc.startAngle + turnSign * (k - 1) * frameAngle;          % angle at the image centre
nLo = floor((disc.startRadiusMm - rMax) / pitchMm - base0 / (2*pi)) - 1;
nHi = ceil((disc.startRadiusMm - rMin) / pitchMm - base0 / (2*pi)) + 1;
turns = (nLo:nHi)';

top = nan(numel(turns), W);  bottom = top;  theta = top;
for j = 1:numel(turns)
    for c = 1:W
        % solve for the edge rows: angle depends weakly on the row, so iterate
        rows = [rowCentre rowCentre];
        for it = 1:3
            along = g.radiusMm + rowSign * (rows - rowCentre) * pMm;
            ang = base0 - turnSign * motionSign * atan2(across(c), along) + 2*pi*turns(j);
            [inner, outer] = synthetic_groove_edges(disc, ang);
            r = [inner(1), outer(2)];
            alongE = sqrt(max(r.^2 - across(c)^2, 0));
            rows = rowCentre + (alongE - g.radiusMm) / (rowSign * pMm);
        end
        top(j, c) = min(rows);  bottom(j, c) = max(rows);  theta(j, c) = mean(ang);
    end
end
inside = all(top >= 1 & bottom <= H, 2);
t.top = top(inside, :);
t.bottom = bottom(inside, :);
t.turn = turns(inside);
t.unwoundAngle = theta(inside, :);
[~, order] = sort(mean(t.top, 2));
t.top = t.top(order, :);  t.bottom = t.bottom(order, :);
t.turn = t.turn(order);  t.unwoundAngle = t.unwoundAngle(order, :);
end
