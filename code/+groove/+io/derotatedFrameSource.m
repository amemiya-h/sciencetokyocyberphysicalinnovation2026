function derot = derotatedFrameSource(source, anglesDeg, outSize, motionSign)
%DEROTATEDFRAMESOURCE  Wrap a frame source to derotate grooves horizontally.
%
%   derot = groove.io.derotatedFrameSource(source, anglesDeg, outSize, motionSign)
%
%   Each frame k is rotated about its centre using anglesDeg(k) (the normal
%   pointing from spindle toward outer rim, degrees from +x with +y down)
%   so that in the returned frame:
%     - grooves run horizontally (along columns)
%     - the outer rim is toward the top (row 1)
%     - the spindle is toward the bottom (spindleDirection = 'down')
%     - disc motion runs rightward (motionDirection = 'right')
%
%   Out-of-bounds rotated corners are returned as NaN (ignored cleanly by
%   groove.mosaic.frameEdges without creating artificial border edges).
%   Pure MATLAB bilinear interpolation (no toolboxes required).

if nargin < 3 || isempty(outSize)
    H = source.frameSize(1);
    W = source.frameSize(2);
    outSize = [round(0.95 * max(H, W)), round(0.90 * min(H, W))];
end
if nargin < 4 || isempty(motionSign)
    motionSign = 1;
end
motionSign = sign(motionSign);
if motionSign == 0, motionSign = 1; end

derot.numFrames = source.numFrames;
derot.frameSize = outSize;
derot.read      = @(i) derotateFrame(source.read(i), anglesDeg(i), outSize, motionSign);
if isfield(source, 'reopen')
    reopen = source.reopen;
    derot.reopen = @() groove.io.derotatedFrameSource(reopen(), anglesDeg, outSize, motionSign);
end
end


function out = derotateFrame(img, normDeg, outSize, motionSign)
[H, W] = size(img);
cy = (H + 1) / 2;
cx = (W + 1) / 2;
outH = outSize(1);
outW = outSize(2);

oy = (1:outH).' - (outH + 1) / 2;     % +oy -> spindle (-n)
ox = (1:outW)   - (outW + 1) / 2;     % +ox -> motion  (motionSign * t)

a = deg2rad(normDeg);
ca = cos(a);
sa = sin(a);
% Source coordinates:
%   t = (-sa, ca),  -n = (-ca, -sa)
sx = cx + (-motionSign * sa) * ox + (-ca) * oy;
sy = cy + ( motionSign * ca) * ox + (-sa) * oy;

x0 = floor(sx);
y0 = floor(sy);
in = (x0 >= 1) & (x0 < W) & (y0 >= 1) & (y0 < H);
out = nan(outH, outW);
if ~any(in(:))
    return
end
fx = sx(in) - x0(in);
fy = sy(in) - y0(in);
i00 = y0(in) + H * (x0(in) - 1);
out(in) = (1 - fx) .* (1 - fy) .* img(i00) ...
        + (    fx) .* (1 - fy) .* img(i00 + H) ...
        + (1 - fx) .* (    fy) .* img(i00 + 1) ...
        + (    fx) .* (    fy) .* img(i00 + H + 1);
end
