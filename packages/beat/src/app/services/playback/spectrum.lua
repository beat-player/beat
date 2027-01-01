-- A small FFT for the now-playing visualiser. Samples arrive from treble's PCM tap in int16 frames,
-- well before they are heard: the player decodes into a staging buffer ahead of the device. So the
-- tap only fills a ring of mono samples numbered on the device's timeline, and every step analyses
-- the window that ends at the frame being heard right now. The meter moves with what is heard, rather
-- than jumping a fifth of a second early whenever a chunk is decoded.
--
-- The samples are real, so the thousand of them are transformed as half as many complex numbers and
-- the two halves told apart afterwards: half the work of a transform that carries an imaginary part
-- of noughts. Its buffers, the window, the twiddles and the order the samples are read in are ffi
-- arrays made once, so a step neither allocates nor re-derives what the previous step already knew.
-- The meter is analysed at 30 Hz and only eased in between: the FFT is not what the eye needs at
-- 60 Hz.
local ffi = require("ffi")
local bit = require("bit")
local PcmRing = require("beat.app.services.playback.pcm")

local N = 1024
local BANDS = 48
local HALF = N / 2

-- The ring holds this many mono frames: more than the staging buffer and the device's own latency
-- put between a decoded frame and a heard one, at any sample rate the player opens.
local RING = PcmRing.CAPACITY
local RING_MASK = RING - 1

-- How a level is read: decibels under the loudest band lately, `RANGE` of them from the top of the
-- strip to the floor. A linear or square-root scale squeezes a mix into the top third of the strip,
-- where nothing seems to move; on decibels a kick or a snare is a jump the eye can follow.
local RANGE = 44
local DECIBELS = 20 / math.log(10)

-- How long the loudest-band reference takes to fall to a third, in seconds: long enough that a
-- quiet bar does not fill the strip with noise, short enough that a quiet passage still moves it.
local TOP_FALL = 0.8

-- How a shown bar follows its level, as time constants in seconds: it rises almost at once, so a
-- hit lands on the frame it is heard, and falls quickly enough that the next one is a new jump.
local ATTACK = 0.018
local RELEASE = 0.06

-- With nothing new heard for this long -- paused, or between tracks -- the levels fall to rest
-- rather than holding the last window up.
local STALE = 0.12

-- How often the spectrum is worked out. Twice the animation's own 30 Hz: a fast 30 Hz animation
-- reading a 60 Hz meter sees every other window, while a 60 Hz animation reading a 30 Hz meter is
-- what a display-rate repaint has always shown. The bars ease between analyses.
local ANALYSIS = 1 / 30

-- The ffi types are looked up once: `ffi.typeof` in a hot function is a per-call allocation.
local DOUBLE = ffi.typeof("double[?]")
local FLOAT = ffi.typeof("float[?]")

-- The Hann window, shared by every instance because nothing writes to it.
---@type ffi.ptr<ffi.double>
local WINDOW = ffi.new(DOUBLE, N)
for at = 0, N - 1 do WINDOW[at] = 0.5 - 0.5 * math.cos(2 * math.pi * at / (N - 1)) end

-- The twiddles: the turns of a circle cut in `N`, three quarters of the way round, which is as far
-- as a stage that takes four at a time reaches. Precomputing them also stops the rounding drift of
-- working each out from the last.
local TURNS = N * 3 / 4
---@type ffi.ptr<ffi.double>
local COS = ffi.new(DOUBLE, TURNS)
---@type ffi.ptr<ffi.double>
local SIN = ffi.new(DOUBLE, TURNS)
for at = 0, TURNS - 1 do
	local angle = -2 * math.pi * at / N
	COS[at] = math.cos(angle)
	SIN[at] = math.sin(angle)
end

-- Where each complex number of the first stage is read from: its index with the bits the other way
-- round, doubled, because one is two samples beside each other.
---@type ffi.ptr<ffi.uint16_t>
local ORDER = ffi.new("uint16_t[?]", HALF)
for at = 0, HALF - 1 do
	local value, out = at, 0
	for _ = 1, 9 do
		out = out * 2 + bit.band(value, 1)
		value = bit.rshift(value, 1)
	end
	ORDER[at] = out * 2
end

-- The transform's numbers while it runs, and then the power of each bin. One set serves every
-- spectrum: each analysis writes all of it before it reads any.
---@type ffi.ptr<ffi.double>
local REAL = ffi.new(DOUBLE, HALF)
---@type ffi.ptr<ffi.double>
local IMAG = ffi.new(DOUBLE, HALF)
---@type ffi.ptr<ffi.double>
local POWER = ffi.new(DOUBLE, HALF)

-- Which band each bin is in. The edges are logarithmic, which is what makes a bass note and a
-- cymbal both visible instead of one filling half the strip, and every band has a bin of its own.
---@type ffi.ptr<ffi.uint8_t>
local BAND_OF = ffi.new("uint8_t[?]", HALF)
-- The loudest bin of each band, as a power.
---@type ffi.ptr<ffi.double>
local LOUDEST = ffi.new(DOUBLE, BANDS + 1)
-- What a band's amplitude is multiplied by. FFT bins are scaled by the window length, so a bin is
-- brought back to the amplitude of the signal and the meter's scale is the same at every FFT size.
-- On top of it is a pink-ish tilt: a mix has far less energy at 10 kHz than at 100 Hz, so without it
-- the right half of the strip is almost always dark. The boost is gentle and bounded.
---@type ffi.ptr<ffi.double>
local BAND_SCALE = ffi.new(DOUBLE, BANDS + 1)
do
	local first = 1
	for band = 1, BANDS do
		local last = math.max(first, math.floor(HALF ^ (band / BANDS) + 0.5))
		if band == BANDS then last = HALF - 1 end
		for bin = first, last do BAND_OF[bin] = band end
		first = last + 1
		BAND_SCALE[band] = 2 / N * (1 + 5 * ((band - 1) / (BANDS - 1)) ^ 1.3)
	end
end

---@class beat.Spectrum
---@field ring ffi.ptr<ffi.float> # Mono samples, indexed by device frame modulo RING
---@field written number # The device frame after the last one the tap wrote
---@field floor number # The first frame of the current timeline: earlier ones are not this track's
---@field analysedAt number? # The heard frame the levels were last worked out for
---@field heardAt number? # When the heard frame last moved
---@field lastAnalysis number? # When the FFT last ran, which is what the analysis rate is timed by
---@field heard number? # Which frame that was at the last step
---@field steppedAt number? # When `step` last ran, which is what the easing is timed by
---@field levels number[]
---@field display number[] # What the meter shows, eased toward `levels` every frame
---@field shown boolean
---@field peaks number[] # Uncompressed band peaks, kept for tuning the meter's response
---@field top number # The loudest band lately, which is the meter's reference
---@field resumePending boolean? # Whether the tap has still to feed a whole window since the window was shown again
---@field resumeFloor number? # The floor when the window was shown again, so a stale timeline is not mistaken for fresh audio
local Spectrum = {}
Spectrum.__index = Spectrum

---@param ring ffi.ptr<ffi.float>? # The mono ring to read; by default one of this instance's own
---@return beat.Spectrum
function Spectrum.new(ring)
	local levels, display, peaks = {}, {}, {}
	for at = 1, BANDS do levels[at], display[at], peaks[at] = 0, 0, 0 end

	return setmetatable({
		ring = ring or ffi.new(FLOAT, RING),
		written = 0,
		floor = 0,
		analysedAt = nil,
		heardAt = nil,
		lastAnalysis = nil,
		steppedAt = nil,
		levels = levels,
		display = display,
		shown = false,
		peaks = peaks,
		top = 0
	}, Spectrum)
end

--- Reads a window of the ring that starts at `from`, in the order the transform wants it, and takes
--- the first four of a kind together: that stage turns nothing, so it is only additions. A frame from
--- before `oldest` is not this track's audio, and is silence.
---@param ring ffi.ptr<ffi.float>
---@param from number
---@param oldest number
local function firstStage(ring, from, oldest)
	local real, imag, order, window, mask = REAL, IMAG, ORDER, WINDOW, RING_MASK
	-- An index into the window rather than a frame of the ring: what is before it reads as nought.
	local start = math.max(0, oldest - from)

	for at = 0, HALF - 1, 4 do
		local a, b, c, d = order[at], order[at + 1], order[at + 2], order[at + 3]
		local ar, ai, br, bi, cr, ci, dr, di = 0, 0, 0, 0, 0, 0, 0, 0
		if a >= start then ar = ring[bit.band(from + a, mask)] * window[a] end
		if a + 1 >= start then ai = ring[bit.band(from + a + 1, mask)] * window[a + 1] end
		if b >= start then br = ring[bit.band(from + b, mask)] * window[b] end
		if b + 1 >= start then bi = ring[bit.band(from + b + 1, mask)] * window[b + 1] end
		if c >= start then cr = ring[bit.band(from + c, mask)] * window[c] end
		if c + 1 >= start then ci = ring[bit.band(from + c + 1, mask)] * window[c + 1] end
		if d >= start then dr = ring[bit.band(from + d, mask)] * window[d] end
		if d + 1 >= start then di = ring[bit.band(from + d + 1, mask)] * window[d + 1] end

		local sr, si, tr, ti = ar + br, ai + bi, ar - br, ai - bi
		local ur, ui, vr, vi = cr + dr, ci + di, cr - dr, ci - di
		real[at], imag[at] = sr + ur, si + ui
		real[at + 1], imag[at + 1] = tr + vi, ti - vr
		real[at + 2], imag[at + 2] = sr - ur, si - ui
		real[at + 3], imag[at + 3] = tr - vi, ti + vr
	end
end

--- One stage of the transform: four runs of `width` numbers beside each other made into one of four
--- times that. It is one flat loop over the stage's butterflies rather than one over the runs with
--- another inside it, which is what the trace compiler can follow.
---@param width number # A power of two
local function stage(width)
	local real, imag, cosines, sines = REAL, IMAG, COS, SIN
	local low, turn = width - 1, N / (width * 4)

	for butterfly = 0, HALF / 4 - 1 do
		local offset = bit.band(butterfly, low)
		local a = (butterfly - offset) * 4 + offset
		local b = a + width
		local c = b + width
		local d = c + width
		local k = offset * turn

		local wr, wi, xr, xi = cosines[k * 2], sines[k * 2], real[b], imag[b]
		local br, bi = wr * xr - wi * xi, wr * xi + wi * xr
		wr, wi, xr, xi = cosines[k], sines[k], real[c], imag[c]
		local cr, ci = wr * xr - wi * xi, wr * xi + wi * xr
		wr, wi, xr, xi = cosines[k * 3], sines[k * 3], real[d], imag[d]
		local dr, di = wr * xr - wi * xi, wr * xi + wi * xr

		local ar, ai = real[a], imag[a]
		local sr, si, tr, ti = ar + br, ai + bi, ar - br, ai - bi
		local ur, ui, vr, vi = cr + dr, ci + di, cr - dr, ci - di
		real[a], imag[a] = sr + ur, si + ui
		real[b], imag[b] = tr + vi, ti - vr
		real[c], imag[c] = sr - ur, si - ui
		real[d], imag[d] = tr - vi, ti + vr
	end
end

--- The last stage, which takes two at a time: the runs were an odd number of twos long.
local function lastStage()
	local real, imag, cosines, sines = REAL, IMAG, COS, SIN
	local half = HALF / 2

	for even = 0, half - 1 do
		local odd = even + half
		local wr, wi, xr, xi = cosines[even * 2], sines[even * 2], real[odd], imag[odd]
		local tr, ti = wr * xr - wi * xi, wr * xi + wi * xr
		local ar, ai = real[even], imag[even]
		real[even], imag[even] = ar + tr, ai + ti
		real[odd], imag[odd] = ar - tr, ai - ti
	end
end

--- The power of every bin but the first, which is the level the window sits at and no band's. The
--- transform was of the even samples and the odd ones as one complex number, and what it came to for
--- a bin and for its mirror is enough to tell the two apart and put them together.
local function powers()
	local real, imag, power, cosines, sines = REAL, IMAG, POWER, COS, SIN

	for bin = 1, HALF / 2 do
		local mirror = HALF - bin
		local ar, ai, br, bi = real[bin], imag[bin], real[mirror], imag[mirror]
		local er, ei = (ar + br) * 0.5, (ai - bi) * 0.5
		local xr, xi = (ai + bi) * 0.5, (br - ar) * 0.5
		local wr, wi = cosines[bin], sines[bin]
		local tr, ti = wr * xr - wi * xi, wr * xi + wi * xr
		local r, i = er + tr, ei + ti
		power[bin] = r * r + i * i
		r, i = er - tr, ei - ti
		power[mirror] = r * r + i * i
	end
end

--- Puts the power of each bin of the window that starts at `from` into `POWER`.
---@param ring ffi.ptr<ffi.float>
---@param from number
---@param oldest number
local function analyse(ring, from, oldest)
	firstStage(ring, from, oldest)
	stage(4)
	stage(16)
	stage(64)
	lastStage()
	powers()
end

--- Writes a decoded chunk into the ring, mixed to mono, at the device frames it will be heard at.
--- A chunk that starts before the last one ended is a new timeline -- a seek, a stop, another
--- track loaded -- and what the ring held before it is not this audio.
--- The mono and stereo cases are flat loops of their own: a track is almost always one or the
--- other, and the inner per-channel loop only pays when the device is neither.
---@param samples ffi.ptr<ffi.int16_t> # int16 samples
---@param frames number
---@param channels number
---@param startFrame number? # The device frame of its first sample; default right after the last chunk
function Spectrum:feed(samples, frames, channels, startFrame)
	if samples == nil or frames <= 0 then return end

	startFrame = startFrame or self.written
	if startFrame ~= self.written then
		self.floor = startFrame
		self.analysedAt = nil
		self.lastAnalysis = nil
	end

	local skip = math.max(0, frames - RING)
	local ring, mask = self.ring, RING_MASK
	local data = samples
	local scale = 1 / 32768

	if channels == 1 then
		for at = skip, frames - 1 do
			ring[bit.band(startFrame + at, mask)] = data[at] * scale
		end
	elseif channels == 2 then
		local mixed = 0.5 * scale
		for at = skip, frames - 1 do
			local index = at * 2
			ring[bit.band(startFrame + at, mask)] = (data[index] + data[index + 1]) * mixed
		end
	else
		local channelScale = 1 / (channels * 32768)
		for at = skip, frames - 1 do
			local index = at * channels
			local sum = 0
			for channel = 0, channels - 1 do sum = sum + data[index + channel] end
			ring[bit.band(startFrame + at, mask)] = sum * channelScale
		end
	end

	self.written = startFrame + frames
end

--- Moves the ring's timeline to what the audio thread last wrote. The samples themselves cross in
--- the shared ring; this only carries the two frame counts a snapshot knows. A written frame
--- going backwards is a new timeline -- a reload, a seek, a stop -- and what the ring held before
--- it is not this track's audio.
---@param written number?
---@param floor number?
function Spectrum:sync(written, floor)
	if written == nil then return end
	if written == self.written and (floor == nil or floor == self.floor) then return end

	if written < self.written or (floor ~= nil and floor ~= self.floor) then
		self.floor = floor or 0
		self.analysedAt = nil
		self.heardAt = nil
		self.lastAnalysis = nil
	end
	self.written = written
end

--- The window is back on screen and the tap has started feeding again. What the ring held under
--- the frame being heard is not new audio: the tap stopped while the window was hidden, so the
--- first window analysed after it starts again would splice the last thing heard before the window
--- went away onto what is heard now. The bands already on screen are kept and eased, and the next
--- analysis waits for `sync` to move the floor to where the feed resumed and for a whole window of
--- that feed -- 1024 frames, tens of milliseconds -- to be in the ring. That window is then read at
--- the newest frame written rather than at the frame being heard, which is still staging behind the
--- feed; the meter moves on the frame the window is shown again, and `step` goes back to the heard
--- frame once playback has reached the feed.
---@param now number
function Spectrum:resume(now)
	self.resumePending = true
	self.resumeFloor = self.floor
	self.analysedAt = nil
	self.lastAnalysis = nil
	-- Easing restarts at this frame rather than a second before it, and the held bands are not
	-- taken for silence while the new window fills.
	self.steppedAt = now
	self.heardAt = now
end

--- Turns the powers into bands: each is its loudest bin.
---@param self beat.Spectrum
---@param elapsed number # Seconds since the last analysis, which is what the reference falls by
local function bandsInto(self, elapsed)
	local levels, peaks = self.levels, self.peaks
	local power, loudest, bandOf, scale = POWER, LOUDEST, BAND_OF, BAND_SCALE
	local top = 0

	for band = 1, BANDS do loudest[band] = 0 end
	for bin = 1, HALF - 1 do
		local band = bandOf[bin]
		loudest[band] = math.max(loudest[band], power[bin])
	end
	for band = 1, BANDS do
		local peak = math.sqrt(loudest[band]) * scale[band]
		peaks[band] = peak
		top = math.max(top, peak)
	end

	-- The reference is the loudest band lately, falling slowly, and never so low that the noise
	-- floor of a silent stretch is drawn as music.
	self.top = math.max(top, self.top * math.exp(-elapsed / TOP_FALL), 0.002)

	local reference = self.top
	for band = 1, BANDS do
		local peak = peaks[band]
		local value = 0
		if peak ~= nil and peak > 0 then
			value = 1 + DECIBELS * math.log(peak / reference) / RANGE
			if value < 0 then
				value = 0
			elseif value > 1 then
				value = 1
			end
			-- A steep curve keeps the quiet bands low and lets a hit reach most of the strip.
			value = value ^ 2.2
		end
		levels[band] = value
	end
end

--- Analyses the window that ends at the frame being heard, when that has moved and a step is due,
--- and eases the shown meter toward it. Returns whether the meter changed, and whether it is still
--- easing -- which is what says a frame is worth drawing every tick even after the audio has stopped.
---@param now number
---@param heard number? # The device frame being heard now; default the last frame fed
---@return boolean changed
---@return boolean easing
function Spectrum:step(now, heard)
	local changed = false
	local easing = false
	local elapsed = self.steppedAt ~= nil and math.max(0, now - self.steppedAt) or 0
	self.steppedAt = now

	local finish = math.min(heard or self.written, self.written)
	self.heard = finish

	-- A window shown again: the tap stopped while it was hidden, so the stretch between the last
	-- frame it fed and where the feed resumes is a gap in the ring. Until the frame being heard is
	-- past that gap and a whole window of the new feed, the newest whole window of the ring is the
	-- only one that is all fresh audio -- and showing it is what makes the meter move on the frame
	-- the window is shown again, rather than holding the last bands for the staging delay it takes
	-- playback to reach the feed. See `Spectrum:resume`.
	if self.resumePending then
		local from = self.floor
		-- The floor moving is the tap's timeline moving: before it does, `written` and `floor` are
		-- both frozen where the window went away, and a window read out of them is the audio from
		-- before the hide rather than a fresh one. Waiting for that move is what keeps a stale
		-- analysis from standing in until the feed resumes.
		if from ~= self.resumeFloor and self.written - from >= N then
			if finish >= from + N then
				self.resumePending = nil
				self.resumeFloor = nil
			else
				finish = self.written
			end
		else
			finish = nil
		end
	end

	if finish ~= nil and finish > self.floor and finish ~= self.analysedAt then
		-- The bands move with the music, but the FFT only runs as often as the eye can read it:
		-- between analyses the display eases toward the bands the last one left.
		if self.lastAnalysis == nil or now - self.lastAnalysis >= ANALYSIS then
			local sinceAnalysis = self.heardAt ~= nil and math.max(0, now - self.heardAt) or 0
			self.lastAnalysis = now
			self.analysedAt = finish
			self.heardAt = now

			analyse(self.ring, finish - N, math.max(self.floor, self.written - RING))
			bandsInto(self, sinceAnalysis)
			-- The FFT changes the targets, not what is on screen yet: the easing loop below is
			-- what says whether the shown bars moved, so a silent window does not ask for a
			-- repaint just because it was analysed.
		end
	elseif self.heardAt ~= nil and now - self.heardAt > STALE then
		-- Nothing new is being heard: the meter comes down rather than freezing on the last window.
		for band = 1, BANDS do self.levels[band] = 0 end
	end

	local rise = 1 - math.exp(-elapsed / ATTACK)
	local fall = 1 - math.exp(-elapsed / RELEASE)
	local levels, display = self.levels, self.display
	for band = 1, BANDS do
		local target = levels[band] or 0
		local old = display[band] or 0
		local shown = old

		if not self.shown then
			shown = target
		elseif target > shown then
			shown = shown + (target - shown) * rise
		else
			shown = shown + (target - shown) * fall
		end

		if math.abs(shown - old) > 0.0005 then
			changed = true
			easing = true
		end
		display[band] = shown
	end
	self.shown = true

	return changed, easing
end

--- The smoothed levels, low frequency first.
---@return number[]
function Spectrum:values()
	return self.display
end

-- How many of them there are.
Spectrum.BANDS = BANDS

--- The power of every frequency at the last analysis, 512 from the lowest up, and what the root of one is multiplied
--- by to be an amplitude. Written over by the next.
---@return ffi.ptr<ffi.double> power
---@return number scale
function Spectrum.power() return POWER, 2 / N end

function Spectrum:clear()
	for at = 1, BANDS do self.levels[at], self.display[at] = 0, 0 end
	self.top = 0
	self.shown = false
	self.written = 0
	self.floor = 0
	self.analysedAt = nil
	self.heardAt = nil
	self.lastAnalysis = nil
	self.steppedAt = nil
	self.resumePending = nil
	self.resumeFloor = nil
end

return Spectrum
