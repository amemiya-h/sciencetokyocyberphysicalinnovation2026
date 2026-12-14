function [ring, report, s] = v6_process_freehand(source, cfg, s)
%V6_PROCESS_FREEHAND  v6 version of groove.processFreehand (hand-turned video).
%   [ring, report, s] = v6_process_freehand(source, cfg, s)
%
%   Identical to the original processFreehand except that every frame's
%   edges come from v6_frame_edges (v5 detector) instead of
%   groove.mosaic.frameEdges. Registration, averaging, the odd/even noise
%   measurement, unwinding and the report are their code, unchanged, so
%   report.noise can be compared band by band with their run on the same
%   video. Then the optional v5 Tikhonov step on the final edges.
%
%   cfg.run.edgeCache works as in their code but should name a different
%   file from theirs (the edges are different).

cfg.frameHeight = source.frameSize(1);
if ~isfield(s, 'expectedPx')
    s = v6_expected_width(source.read(1), s);
end

cache = cfg.run.edgeCache;
key.v6 = s;
key.numFrames = source.numFrames;
key.frameSize = source.frameSize;
allEdges = {};
stage = tic;
if ~isempty(cache) && exist(cache, 'file') == 2
    loaded = load(cache);
    if isfield(loaded, 'key') && isequal(loaded.key, key)
        fprintf('Loading v6 groove edges from %s\n', cache);
        allEdges = loaded.allEdges;
    end
    clear loaded
end
if isempty(allEdges)
    fprintf('v6: reading groove edges from %d frames\n', source.numFrames);
    allEdges = extract_all(source, cfg, s);
    if ~isempty(cache)
        save(cache, 'allEdges', 'key', '-v7.3');
    end
end
edgeSeconds = toc(stage);

[ring, report] = groove.mosaic.fromEdges(allEdges, cfg);
report.timing.edgeSeconds = edgeSeconds;
ring = v6_tikhonov_ring(ring, s);
fprintf('v6: recovered %d groove turns, %.1f s of audio\n', ring.numTurns, ...
        numel(ring.inner) / ring.sampleRate);
end


function allEdges = extract_all(source, cfg, s)
% As groove.mosaic.extractAllEdges, with v6_frame_edges per frame
numFrames = source.numFrames;
canReopen = isfield(source, 'reopen');
if ~(cfg.run.parallel && canReopen)
    allEdges = cell(1, numFrames);
    for k = 1:numFrames
        allEdges{k} = v6_frame_edges(source.read(k), cfg, s);
        if mod(k, 100) == 0
            fprintf('  v6 edges: frame %d of %d\n', k, numFrames);
        end
    end
    return
end
chunkSize = 25;
starts = 1:chunkSize:numFrames;
chunks = cell(1, numel(starts));
reopen = source.reopen;
parfor c = 1:numel(starts)
    reader = reopen();
    frames = starts(c):min(starts(c) + chunkSize - 1, numFrames);
    result = cell(1, numel(frames));
    for n = 1:numel(frames)
        result{n} = v6_frame_edges(reader.read(frames(n)), cfg, s);
    end
    chunks{c} = result;
end
allEdges = [chunks{:}];
end
