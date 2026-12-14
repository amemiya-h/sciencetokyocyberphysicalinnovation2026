function s = v6_expected_width(frame, s)
%V6_EXPECTED_WIDTH  Set s.expectedPx from the data if it was not given.
%   s = v6_expected_width(frame, s)
%   frame  any image with grooves running horizontally (columns = profiles)
%   With no expected width, every falling edge is paired with its NEAREST
%   valid rising edge (expected width set to the minimum allowed), and the
%   median width of those pairs becomes the expected width for the rest of
%   the run. (A guess in the middle of the range can pair a groove's first
%   edge with the NEXT groove's second edge when the land is narrow.)

if ~isempty(s.expectedWidthUm)
    s.expectedPx = s.expectedWidthUm / s.pixelUm;
    return
end
s.expectedPx = s.minWidthUm / s.pixelUm;
[low, high] = v6_edge_pairs(double(frame), s);
if numel(low) < 10
    error('v6:noGrooves', 'No grooves found to measure the width from.');
end
s.expectedPx = median(high - low);
s.expectedWidthUm = s.expectedPx * s.pixelUm;
fprintf('v6: expected groove width %.1f um (measured)\n', s.expectedWidthUm);
end
