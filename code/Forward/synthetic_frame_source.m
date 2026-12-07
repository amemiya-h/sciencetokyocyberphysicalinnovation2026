function source = synthetic_frame_source(folder)
%SYNTHETIC_FRAME_SOURCE  Read a saved synthetic record as a frame source.
%   source = synthetic_frame_source(folder)
%
%   folder  the output folder of forward_model_physics (holding record.avi,
%           record_frames.mat or frames/*.png, and truth.mat)
%   source.numFrames, source.frameSize, source.read(k) -> frame k as a
%   double image 0..1 (the same interface as the groupmate's frame sources,
%   so it can be passed straight to groove.processRing, v6_process_ring, ...)
%   source.truthFile  path of truth.mat
%
%   Uses record_frames.mat if present, then the PNG frames, then the AVI.
%   (To read the AVI with the groupmate's own reader instead:
%    source = groove.io.videoFrameSource(fullfile(folder, 'record.avi')).)

source.truthFile = fullfile(folder, 'truth.mat');
matFile = fullfile(folder, 'record_frames.mat');
pngList = dir(fullfile(folder, 'frames', 'frame_*.png'));
aviFile = fullfile(folder, 'record.avi');

if exist(matFile, 'file')
    S = load(matFile);
    frames = S.frames;
    source.numFrames = size(frames, 3);
    source.frameSize = [size(frames, 1), size(frames, 2)];
    source.read = @(k) double(frames(:, :, k)) / 255;
elseif ~isempty(pngList)
    names = sort({pngList.name});
    first = imread(fullfile(folder, 'frames', names{1}));
    source.numFrames = numel(names);
    source.frameSize = size(first(:, :, 1));
    source.read = @(k) double(imread(fullfile(folder, 'frames', names{k}))) / 255;
elseif exist(aviFile, 'file')
    v = VideoReader(aviFile);
    source.numFrames = v.NumFrames;
    source.frameSize = [v.Height, v.Width];
    source.read = @(k) double(read(v, k)) / 255;
else
    error('synthetic_frame_source:none', 'No frames found in %s', folder);
end
end
