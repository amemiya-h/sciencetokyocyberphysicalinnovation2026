function sigma = estimate_noise(d, order)
% Noise level from the differences of the data: for white noise of
% standard deviation sigma, 2nd differences have sd sigma*sqrt(6).
% The median absolute value is robust to the real signal and outliers.
if order == 1
    e = diff(d); scale = sqrt(2);
else
    e = diff(d, 2); scale = sqrt(6);
end
sigma = 1.4826 * median(abs(e - median(e))) / scale;
end
