function edges = v6_frame_edges(frame, cfg, s)
%V6_FRAME_EDGES  Drop-in for groove.mosaic.frameEdges using the v5 detector.
%   edges = v6_frame_edges(frame, cfg, s)
%
%   Same output as the original frameEdges, so the rest of their
%   hand-turned pipeline (registration, mosaic, noise, unwinding, audio)
%   runs unchanged:
%     edges.top, edges.bottom  row of each groove's upper and lower edge at
%                              every image column (numGrooves x width,
%                              single, NaN where not found), top to bottom
%     edges.rows               each groove's mean row near the image centre
%
%   Steps: v6_edge_pairs on every column (each column is one profile
%   across the grooves); grooves seeded in a band of columns at the image
%   centre and followed sideways (as frameEdges does); then the v5 width
%   gate along each groove.

frame = double(frame);
width = size(frame, 2);
[low, high, col] = v6_edge_pairs(frame, s);

% Detections per column, in row order
count  = accumarray(col(:), 1, [width, 1]);
offset = [0; cumsum(count)];
centreColumn = round(width / 2);

% Which grooves exist: decided from a band of columns at the centre, so a
% speck that hides a groove in one column cannot lose it for the frame
seedColumns = max(1, centreColumn - 10):min(width, centreColumn + 10);
inBand = offset(seedColumns(1)) + 1:offset(seedColumns(end) + 1);
centres = sort((low(inBand) + high(inBand)) / 2);
numGrooves = 0;
seed = [];
if numel(centres) >= 2
    split = 0.5 * median(high(inBand) - low(inBand));
    starts = [1; find(diff(centres) > split) + 1];
    stops = [starts(2:end) - 1; numel(centres)];
    enough = (stops - starts + 1) >= numel(seedColumns) / 2;
    starts = starts(enough); stops = stops(enough);
    numGrooves = numel(starts);
    seed = zeros(numGrooves, 1);
    for g = 1:numGrooves
        seed(g) = median(centres(starts(g):stops(g)));
    end
end

edges.top = nan(numGrooves, width, 'single');
edges.bottom = nan(numGrooves, width, 'single');
if numGrooves >= 2
    gate = 0.2 * median(diff(seed));          % a fifth of the pitch
else
    gate = s.expectedPx / 2;
end

% Follow each groove sideways from the centre, one column at a time
for direction = [1, -1]
    last = seed;
    if direction == 1, c = centreColumn; else, c = centreColumn - 1; end
    while numGrooves > 0 && c >= 1 && c <= width
        here = offset(c) + (1:count(c)).';
        if ~isempty(here)
            centre = (low(here) + high(here)) / 2;
            [distance, nearest] = min(abs(centre(:).' - last(:)), [], 2);
            found = distance < gate;
            edges.top(found, c) = low(here(nearest(found)));
            edges.bottom(found, c) = high(here(nearest(found)));
            last(found) = centre(nearest(found));
        end
        c = c + direction;
    end
end

% v5 width gate along each groove (in pixels)
[t, b] = v6_width_gate(double(edges.top), double(edges.bottom), ...
                       s.maxWidthChangeUm / s.pixelUm, odd_window(s.widthWindowUm / s.pixelUm));
edges.top = single(t);
edges.bottom = single(b);
edges.rows = groove.mosaic.centreRows(edges);
end


function n = odd_window(samples)
% Window length in samples: odd, at least 3
n = max(3, 2 * floor(round(samples) / 2) + 1);
end
