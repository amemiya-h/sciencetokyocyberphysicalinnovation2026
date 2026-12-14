function edges = v6_extract_edges(source, cfg, s)
%V6_EXTRACT_EDGES  Drop-in for groove.scan.extractEdges using the v5 detector.
%   edges = v6_extract_edges(source, cfg, s)
%
%   Same output as the original extractEdges (motorised route):
%     edges.inner, edges.outer  radius (mm) of each groove's spindle-side
%                               and rim-side edge, maxGrooves x numColumns
%     edges.samplesPerRev
%   Geometry (which slice of which frame is each audio sample, the
%   sagitta correction, row -> radius) is the original +groove
%   groove.scan.geometry and groove.scan.sliceProfile; only the edge
%   finding is replaced. All columns that come from one frame are
%   collected into one block and detected together (vectorised).

geo = groove.scan.geometry(cfg, source);
inner = nan(cfg.detect.maxGrooves, geo.numColumns);
outer = nan(cfg.detect.maxGrooves, geo.numColumns);
height = source.frameSize(1);

for frameIndex = 1:source.numFrames
    columns = find(geo.frameOf == frameIndex);
    if isempty(columns)
        continue
    end
    frame = double(source.read(frameIndex));
    block = zeros(height, numel(columns));
    for k = 1:numel(columns)
        block(:, k) = groove.scan.sliceProfile(frame, geo.leftEdge(columns(k)), ...
                                               geo.rightEdge(columns(k)));
    end
    [low, high, col] = v6_edge_pairs(block, s);
    for k = 1:numel(columns)
        here = col == k;
        n = min(nnz(here), cfg.detect.maxGrooves);
        if n == 0, continue; end
        lo = low(here); hi = high(here);
        column = columns(k);
        radiusA = rowToRadius(lo(1:n), cfg, geo) + geo.sagittaMm(column);
        radiusB = rowToRadius(hi(1:n), cfg, geo) + geo.sagittaMm(column);
        inner(1:n, column) = min(radiusA, radiusB);
        outer(1:n, column) = max(radiusA, radiusB);
    end
end

if ~cfg.turntable.playbackDirection
    inner = fliplr(inner);
    outer = fliplr(outer);
end
edges.inner = inner;
edges.outer = outer;
edges.samplesPerRev = geo.samplesPerRev;
end


function radius = rowToRadius(row, cfg, geo)
% Same conversion as groove.scan.extractEdges
radius = cfg.ring.radiusMm + geo.rowSign * (row - geo.centreRow) * geo.pixelMm;
end
