-- The math inside the equalizer service: the ten bands it exposes, the presets that make them
-- useful without asking someone to know what 310 Hz should sound like, and the conversions between
-- saved gains, preset gains and the bands the audio player takes. Nothing outside the service's
-- folder needs the numbers without the rules that go with them.
-- The numbers are gains in dB; they are deliberately gentle enough that the preset names describe a
-- broad shape rather than a caricature, and the two bass presets move different parts of the low end.
local equalizer = {}

equalizer.frequencies = { 60, 170, 310, 600, 1000, 3000, 6000, 12000, 14000, 16000 }
equalizer.labels = { "60", "170", "310", "600", "1k", "3k", "6k", "12k", "14k", "16k" }
-- As narrow as it takes for each to be its own: the last three are close together.
local WIDTHS = { 1.1, 1.3, 1.4, 1.4, 1.1, 1.1, 1.3, 2.2, 3.5, 2.5 }
-- What there was before these, for settings that are from then.
local OLD_FREQUENCIES = { 60, 230, 910, 3600, 14000 }
equalizer.minimum = -12
equalizer.maximum = 12

-- The preamp fader is shallower than a band's: it is a correction for the boosts above it, and
-- the imported profile brings its own preamp which is added on top. The sum the player hears is
-- held to the wider range the audio player's own preamp accepts.
equalizer.preampMinimum = -12
equalizer.preampMaximum = 6
equalizer.preampFloor = -24
equalizer.preampCeiling = 12

---@class beat.EqualizerPreset
---@field id string
---@field name string
---@field gains number[]
---@field custom boolean?

---@class beat.EqualizerCustomPreset
---@field name string
---@field gains number[]

---@type beat.EqualizerPreset[]
equalizer.presets = {
	{ id = "flat", name = "Flat", gains = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 } },
	-- What this one is, is another for each song: see `listen.lua`.
	{ id = "auto", name = "Auto", gains = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 } },
	{ id = "speaker", name = "Speaker", gains = { 4, 0.5, 0.5, 0, -1, 1.5, 0.5, 1.5, 1.5, 1.5 } },
	{ id = "lowBass", name = "Low Bass", gains = { 8, 1.5, 1, 0, 0, 0, 0, 0, 0, 0 } },
	{ id = "highBass", name = "High Bass", gains = { 2, 4, 4, 0.5, 2, 0, 0, 0, 0, 0 } },
	{ id = "club", name = "DJ Club", gains = { 5, 2, 1.5, 0, 0, 1.5, 1, 2.5, 2.5, 2 } },
	{ id = "vocal", name = "Vocal", gains = { -2, 0, 0, 1, 3.5, 2.5, 0.5, 0, 0, 0 } },
	{ id = "treble", name = "Treble", gains = { -1, 0, 0, 0, 1, 3.5, 1.5, 3.5, 3.5, 3.5 } }
}

---@type table<string, beat.EqualizerPreset>
local byId = {}
for _, preset in ipairs(equalizer.presets) do byId[preset.id] = preset end

---@param id string?
---@return beat.EqualizerPreset?
function equalizer.preset(id)
	return id ~= nil and byId[id] or nil
end

---@param value unknown
---@param fallback number
---@return number
local function number(value, fallback)
	if type(value) ~= "number" or value ~= value then return fallback end
	return value
end

---@param value number
---@return number
function equalizer.clamp(value)
	return math.max(equalizer.minimum, math.min(equalizer.maximum, value))
end

---@param value unknown
---@return number
function equalizer.clampPreamp(value)
	local preamp = number(value, 0)
	return math.max(equalizer.preampMinimum, math.min(equalizer.preampMaximum, preamp))
end

--- A band table is what the audio player takes; a gains array is what settings and the screen
--- store. Keeping the conversion here means the two never disagree about order or count.
---@param gains number[]?
---@return treble.Equalizer.Bands
function equalizer.bands(gains)
	local bands = {}
	for at, frequency in ipairs(equalizer.frequencies) do
		bands[at] = { frequency = frequency, gain = equalizer.clamp(number(gains and gains[at], 0)), q = assert(WIDTHS[at]), type = "peak" }
	end
	return bands
end

--- The whole bank the player is given: the ten faders first, then the imported profile's filters
--- underneath them, and the preamp as a hash field on the array. The profile's own preamp is added
--- to the fader's, because the two correct for different things -- the file for its boosts, the
--- person for their own -- and the player applies one gain before every filter.
---@param gains number[]?
---@param preamp number?
---@param profile beat.EqualizerProfile?
---@return treble.Equalizer.Bands
function equalizer.combine(gains, preamp, profile)
	local combined = equalizer.bands(gains)
	if type(profile) == "table" and type(profile.filters) == "table" then
		for _, filter in ipairs(profile.filters) do
			combined[#combined + 1] = {
				frequency = filter.frequency,
				gain = filter.gain,
				q = filter.q,
				type = filter.type
			}
		end
	end
	local profilePreamp = type(profile) == "table" and number(profile.preamp, 0) or 0
	local total = equalizer.clampPreamp(preamp) + profilePreamp
	combined.preamp = math.max(equalizer.preampFloor, math.min(equalizer.preampCeiling, total))
	return combined
end

---@param gains number[]?
---@return number[]
function equalizer.sanitize(gains)
	local clean = {}
	for at = 1, #equalizer.frequencies do
		clean[at] = equalizer.clamp(number(gains and gains[at], 0))
	end
	return clean
end

---@param gains number[]
---@return number[]
function equalizer.copyGains(gains)
	local copy = {}
	for at = 1, #equalizer.frequencies do copy[at] = gains[at] or 0 end
	return copy
end

---@param id string?
---@return number[]
function equalizer.presetGains(id)
	local preset = equalizer.preset(id)
	if preset == nil then return equalizer.sanitize(nil) end
	local copy = {}
	for at = 1, #preset.gains do copy[at] = preset.gains[at] end
	return copy
end

-- ────────────────────────────────────────────────────────────────
-- what the curve shows
-- ────────────────────────────────────────────────────────────────

-- The same RBJ shapes the audio player builds, at a rate the curve can be trusted at. A drawn
-- response is a picture, not playback, so the rate is fixed: the curve must not change shape
-- because whichever device happens to be open picked 44.1 or 48.
equalizer.curvePoints = 96
equalizer.curveMinimum = 20
equalizer.curveMaximum = 20000
equalizer.curveSampleRate = 48000

local LN10 = math.log(10)

--- The coefficients of one band, already divided by a0: b0, b1, b2, a1, a2.
---@param band treble.Equalizer.Band
---@param sampleRate number
---@return number[]?
local function coefficients(band, sampleRate)
	local frequency = number(band.frequency, 0)
	if frequency <= 0 or frequency >= sampleRate * 0.49 then return nil end
	local shape = band.type or "peak"
	local gain = number(band.gain, 0)
	local q = number(band.q, 0)
	if q <= 0 then q = 1.0 end

	local a = 10 ^ (gain / 40)
	local omega = 2 * math.pi * frequency / sampleRate
	local sine, cosine = math.sin(omega), math.cos(omega)
	local alpha = sine / (2 * q)
	local b0, b1, b2, a0, a1, a2

	if shape == "lowshelf" then
		local twoRootAlpha = 2 * math.sqrt(a) * alpha
		b0 = a * ((a + 1) - (a - 1) * cosine + twoRootAlpha)
		b1 = 2 * a * ((a - 1) - (a + 1) * cosine)
		b2 = a * ((a + 1) - (a - 1) * cosine - twoRootAlpha)
		a0 = (a + 1) + (a - 1) * cosine + twoRootAlpha
		a1 = -2 * ((a - 1) + (a + 1) * cosine)
		a2 = (a + 1) + (a - 1) * cosine - twoRootAlpha
	elseif shape == "highshelf" then
		local twoRootAlpha = 2 * math.sqrt(a) * alpha
		b0 = a * ((a + 1) + (a - 1) * cosine + twoRootAlpha)
		b1 = -2 * a * ((a - 1) + (a + 1) * cosine)
		b2 = a * ((a + 1) + (a - 1) * cosine - twoRootAlpha)
		a0 = (a + 1) - (a - 1) * cosine + twoRootAlpha
		a1 = 2 * ((a - 1) - (a + 1) * cosine)
		a2 = (a + 1) - (a - 1) * cosine - twoRootAlpha
	elseif shape == "lowpass" then
		b0 = (1 - cosine) / 2
		b1 = 1 - cosine
		b2 = (1 - cosine) / 2
		a0 = 1 + alpha
		a1 = -2 * cosine
		a2 = 1 - alpha
	elseif shape == "highpass" then
		b0 = (1 + cosine) / 2
		b1 = -(1 + cosine)
		b2 = (1 + cosine) / 2
		a0 = 1 + alpha
		a1 = -2 * cosine
		a2 = 1 - alpha
	else
		b0 = 1 + alpha * a
		b1 = -2 * cosine
		b2 = 1 - alpha * a
		a0 = 1 + alpha / a
		a1 = -2 * cosine
		a2 = 1 - alpha / a
	end

	return { b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0 }
end

---@param bank treble.Equalizer.Bands
---@return { number, number, number, number, number }[]
local function filtersOf(bank)
	local made = {} ---@type { number, number, number, number, number }[]
	for at = 1, #bank do
		local band = bank[at]
		if type(band) == "table" then
			---@type { number, number, number, number, number }?
			local c = coefficients(band, equalizer.curveSampleRate)
			if c ~= nil then made[#made + 1] = c end
		end
	end
	return made
end

---@param filters { number, number, number, number, number }[]
---@param frequency number
---@return number # dB
local function responseAt(filters, frequency)
	local omega = 2 * math.pi * frequency / equalizer.curveSampleRate
	local cosine, sine = math.cos(omega), math.sin(omega)
	local cosine2, sine2 = math.cos(2 * omega), math.sin(2 * omega)
	local total = 0
	for at = 1, #filters do
		local c = assert(filters[at])
		local nr = c[1] + c[2] * cosine + c[3] * cosine2
		local ni = -(c[2] * sine + c[3] * sine2)
		local dr = 1 + c[4] * cosine + c[5] * cosine2
		local di = -(c[4] * sine + c[5] * sine2)
		local denominator = dr * dr + di * di
		if denominator > 1e-12 then total = total + 10 * math.log((nr * nr + ni * ni) / denominator) / LN10 end
	end
	return total
end

--- The summed magnitude response of a bank, in dB, at `curvePoints` frequencies evenly spaced on a
--- log scale from 20 Hz to 20 kHz. The preamp is in the bank's hash field, as it is for the
--- player. This runs when the equalizer changes; a frame only plots the numbers it gave.
---@param bank treble.Equalizer.Bands
---@return number[]
function equalizer.response(bank)
	local filters, count, lowest = filtersOf(bank), equalizer.curvePoints, equalizer.curveMinimum
	local step, logLowest = math.log(equalizer.curveMaximum / lowest) / (count - 1), math.log(lowest)
	local preamp = number(bank.preamp, 0)
	local values = {}
	for index = 1, count do values[index] = preamp + responseAt(filters, math.exp(logLowest + step * (index - 1))) end
	return values
end

--- The gains that sound like those of the five bands there were before.
---@param old number[]
---@return number[]
function equalizer.fromFive(old)
	local before = {} ---@type treble.Equalizer.Bands
	for at, frequency in ipairs(OLD_FREQUENCIES) do before[at] = { frequency = frequency, gain = equalizer.clamp(number(old[at], 0)), q = 1.0, type = "peak" } end
	local wanted, gains = filtersOf(before), equalizer.sanitize(nil)
	-- Each band is heard at the others too, so they are moved towards it together.
	for _ = 1, 24 do
		local now = filtersOf(equalizer.bands(gains))
		for at, frequency in ipairs(equalizer.frequencies) do
			gains[at] = equalizer.clamp(assert(gains[at]) + 0.4 * (responseAt(wanted, frequency) - responseAt(now, frequency)))
		end
	end
	for at, gain in ipairs(gains) do gains[at] = math.floor(gain * 2 + 0.5) / 2 end
	return gains
end

--- Saved gains as they are now: from before there were ten bands, those that sound the same.
---@param gains unknown
---@return number[]
function equalizer.read(gains)
	local isOld = type(gains) == "table" and #(gains --[[@as unknown[] ]]) == #OLD_FREQUENCIES
	return isOld and equalizer.fromFive(gains --[[@as number[] ]]) or equalizer.sanitize(gains --[[@as number[]?]])
end

--- Where a frequency sits across the curve, 0 at 20 Hz and 1 at 20 kHz.
---@param frequency number
---@return number
function equalizer.curveFraction(frequency)
	local hertz = number(frequency, 0)
	if hertz <= equalizer.curveMinimum then return 0 end
	if hertz >= equalizer.curveMaximum then return 1 end
	return math.log(hertz / equalizer.curveMinimum) / math.log(equalizer.curveMaximum / equalizer.curveMinimum)
end

-- The frequency at each of as many places evenly across a picture that has every band in the middle of a column of its own.
local across ---@type number[]?

---@return number[]
local function acrossBands()
	if across ~= nil then return across end
	local frequencies, made = equalizer.frequencies, {} ---@type number[], number[]
	local bands, points = #frequencies, equalizer.curvePoints
	for at = 1, points do
		local place = (at - 1) / (points - 1) * bands + 0.5
		local band = math.max(1, math.min(bands - 1, math.floor(place)))
		local low, high = assert(frequencies[band]), assert(frequencies[band + 1])
		made[at] = math.max(equalizer.curveMinimum, math.min(equalizer.curveMaximum, low * (high / low) ^ (place - band)))
	end
	across = made
	return made
end

--- The same response as the panel shows it: over its bands rather than over the frequencies, which are not evenly apart.
---@param bank treble.Equalizer.Bands
---@return number[]
function equalizer.shape(bank)
	local filters, preamp, values = filtersOf(bank), number(bank.preamp, 0), {} ---@type { number, number, number, number, number }[], number, number[]
	for at, frequency in ipairs(acrossBands()) do values[at] = preamp + responseAt(filters, frequency) end
	return values
end

return equalizer
