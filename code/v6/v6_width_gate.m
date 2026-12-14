function [a, b, rejected] = v6_width_gate(a, b, maxChange, window)
%V6_WIDTH_GATE  Reject sudden width changes along each groove [v5 U3].
%   [a, b, rejected] = v6_width_gate(a, b, maxChange, window)
%
%   a, b       the two edges of each groove (one groove per row, samples
%              along the groove in columns, NaN where not found)
%   maxChange  largest accepted difference from the groove's running
%              width, in the same units as a and b
%   window     samples in the running median (odd)
%
%   Dust on one wall moves only that edge, so the width jumps while the
%   groove itself does not. v5 compared each new width with the median of
%   the last 25 accepted rows; here the median is centred (the whole track
%   is known), which judges the first samples of a track as well as the
%   rest. Rejected samples become NaN and are bridged later.

w = b - a;
med = running_median(w, window);
rejected = abs(w - med) > maxChange;
a(rejected) = NaN;
b(rejected) = NaN;
end


function m = running_median(w, window)
% Median over a centred window along each row, ignoring NaNs. Vectorised:
% the shifted copies of the data are stacked, sorted (NaNs sort last), and
% the middle of the valid values is picked in one step.
half = floor(window / 2);
[numRows, n] = size(w);
padded = [nan(numRows, half), w, nan(numRows, half)];
stack = zeros(window, numRows * n);
for k = 1:window
    stack(k, :) = reshape(padded(:, k:k + n - 1), 1, []);
end
stack = sort(stack, 1);                         % NaNs go to the end
count = sum(~isnan(stack), 1);
lowIdx = max(1, floor((count + 1) / 2));
highIdx = max(1, ceil((count + 1) / 2));
cols = 0:numRows * n - 1;
m = (stack(lowIdx + window * cols) + stack(highIdx + window * cols)) / 2;
m(count == 0) = NaN;
m = reshape(m, numRows, n);
end
