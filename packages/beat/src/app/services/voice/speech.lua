-- sherpa-onnx, which runs the speech models: https://github.com/k2-fsa/sherpa-onnx
local ffi = require("ffi")
local wake = require("beat.app.services.voice.wake")

ffi.cdef([[
	typedef struct {
		int32_t sample_rate, feature_dim;
		const char *encoder, *decoder, *joiner;
		const char *paraformer_encoder, *paraformer_decoder, *zipformer2_ctc;
		const char *tokens;
		int32_t num_threads;
		const char *provider;
		int32_t debug;
		const char *model_type, *modeling_unit, *bpe_vocab, *tokens_buf;
		int32_t tokens_buf_size;
		const char *nemo_ctc, *t_one_ctc;
	} beat_voice_model;

	typedef struct {
		beat_voice_model model;
		const char *decoding_method;
		int32_t max_active_paths, enable_endpoint;
		float rule1_min_trailing_silence, rule2_min_trailing_silence, rule3_min_utterance_length;
		const char *hotwords_file;
		float hotwords_score;
		const char *ctc_graph;
		int32_t ctc_max_active;
		const char *rule_fsts, *rule_fars;
		float blank_penalty;
		const char *hotwords_buf;
		int32_t hotwords_buf_size;
		const char *hr_dict_dir, *hr_lexicon, *hr_rule_fsts;
	} beat_voice_recognizer_config;

	typedef struct {
		beat_voice_model model;
		int32_t max_active_paths, num_trailing_blanks;
		float keywords_score, keywords_threshold;
		const char *keywords_file, *keywords_buf;
		int32_t keywords_buf_size;
	} beat_voice_spotter_config;

	int malloc_trim(size_t pad);

	typedef struct { const char *text, *tokens; const char *const *pieces; const float *times; int32_t count; } beat_voice_result;
	typedef struct { const char *keyword; } beat_voice_keyword;

	const void *SherpaOnnxCreateOnlineRecognizer(const beat_voice_recognizer_config *config);
	void SherpaOnnxDestroyOnlineRecognizer(const void *recognizer);
	const void *SherpaOnnxCreateOnlineStream(const void *recognizer);
	void SherpaOnnxDestroyOnlineStream(const void *stream);
	void SherpaOnnxOnlineStreamAcceptWaveform(const void *stream, int32_t rate, const float *samples, int32_t count);
	void SherpaOnnxOnlineStreamInputFinished(const void *stream);
	int32_t SherpaOnnxIsOnlineStreamReady(const void *recognizer, const void *stream);
	void SherpaOnnxDecodeOnlineStream(const void *recognizer, const void *stream);
	const beat_voice_result *SherpaOnnxGetOnlineStreamResult(const void *recognizer, const void *stream);
	void SherpaOnnxDestroyOnlineRecognizerResult(const beat_voice_result *result);
	int32_t SherpaOnnxOnlineStreamIsEndpoint(const void *recognizer, const void *stream);

	const void *SherpaOnnxCreateKeywordSpotter(const beat_voice_spotter_config *config);
	void SherpaOnnxDestroyKeywordSpotter(const void *spotter);
	const void *SherpaOnnxCreateKeywordStream(const void *spotter);
	int32_t SherpaOnnxIsKeywordStreamReady(const void *spotter, const void *stream);
	void SherpaOnnxDecodeKeywordStream(const void *spotter, const void *stream);
	void SherpaOnnxResetKeywordStream(const void *spotter, const void *stream);
	const beat_voice_keyword *SherpaOnnxGetKeywordResult(const void *spotter, const void *stream);
	void SherpaOnnxDestroyKeywordResult(const beat_voice_keyword *result);
]])

---@class beat.voice.ModelConfig: ffi.cdata*
---@field sample_rate number
---@field feature_dim number
---@field encoder string
---@field decoder string
---@field joiner string
---@field tokens string
---@field provider string
---@field num_threads number

local speech = { RATE = wake.RATE }

--- Gives memory back to the system. Most of what a model had stays with the program otherwise, with glibc.
function speech.trim()
	if jit.os == "Linux" and os.getenv("ANDROID_ROOT") == nil then ffi.C.malloc_trim(0) end
end

---@type ffi.namespace*?
local library

---@param dir string # Where the plugin keeps what it downloaded
---@return ffi.namespace*
function speech.load(dir)
	if library == nil then
		-- The one it needs lies beside it, but not every system looks there.
		local pattern = jit.os == "Windows" and "/runtime/%s.dll" or jit.os == "OSX" and "/runtime/lib%s.dylib" or "/runtime/lib%s.so"
		ffi.load(dir .. pattern:format("onnxruntime"), true)
		library = ffi.load(dir .. pattern:format("sherpa-onnx-c-api"))
	end
	return library
end

---@param model beat.voice.ModelConfig
---@param dir string
---@param threads number
---@return string[] anchors # The config points into these
local function describe(model, dir, threads)
	local anchors = { dir .. "/encoder.onnx", dir .. "/decoder.onnx", dir .. "/joiner.onnx", dir .. "/tokens.txt", "cpu" }
	model.sample_rate, model.feature_dim = speech.RATE, 80
	model.encoder, model.decoder, model.joiner, model.tokens, model.provider = unpack(anchors)
	model.num_threads = threads
	return anchors
end

---@alias beat.voice.Address string|number # Where a loaded model is

--- Loads the model, which takes a moment, and answers where it is, so that a thread can do it for another one.
---@param dir string
---@return beat.voice.Address address
function speech.loadRecognizer(dir)
	local api = speech.load(dir)
	local config = ffi.new("beat_voice_recognizer_config")
	local anchors = describe(config.model, dir .. "/speech", 2)
	-- The few likeliest ways to go on instead of only the best one: a little slower, and clearly better.
	anchors[#anchors + 1] = "modified_beam_search"
	config.decoding_method, config.max_active_paths = anchors[#anchors], 4
	config.enable_endpoint = 1
	-- In seconds: nothing was said, something was said, and somebody does not stop.
	config.rule1_min_trailing_silence, config.rule2_min_trailing_silence, config.rule3_min_utterance_length = 6, 0.8, 12
	local recognizer = api.SherpaOnnxCreateOnlineRecognizer(config)
	if recognizer == nil then error("The speech model could not be loaded", 0) end
	-- As text: phones keep a tag in the first bits of an address, and a number of Lua has no room for all of that.
	local address = ffi.cast("uint64_t", ffi.cast("uintptr_t", recognizer)) --[[@as number]]
	return ("%08x%08x"):format(assert(tonumber(address / 0x100000000ULL)), assert(tonumber(address % 0x100000000ULL)))
end

---@class beat.voice.Recognizer
---@field private api ffi.namespace*
---@field private handle ffi.cdata*?
---@field private stream ffi.cdata*?
local Recognizer = {}
Recognizer.__index = Recognizer

---@param dir string
---@param address beat.voice.Address
---@return beat.voice.Recognizer
function speech.recognizer(dir, address)
	local text = address --[[@as string]]
	local value = ffi.cast("uint64_t", assert(tonumber(text:sub(1, 8), 16))) * 0x100000000ULL + assert(tonumber(text:sub(9), 16))
	return setmetatable({ api = speech.load(dir), handle = ffi.cast("const void*", ffi.cast("uintptr_t", value)), stream = nil }, Recognizer)
end

--- Forgets what was said, and starts again.
function Recognizer:start()
	if self.stream ~= nil then self.api.SherpaOnnxDestroyOnlineStream(self.stream) end
	self.stream = self.api.SherpaOnnxCreateOnlineStream(self.handle)
end

---@param samples ffi.cdata* # float*, from -1 to 1
---@param count number
function Recognizer:hear(samples, count)
	self.api.SherpaOnnxOnlineStreamAcceptWaveform(self.stream, speech.RATE, samples, count)
	while self.api.SherpaOnnxIsOnlineStreamReady(self.handle, self.stream) ~= 0 do
		self.api.SherpaOnnxDecodeOnlineStream(self.handle, self.stream)
	end
end

---@param from number? # Only the words that start later, in seconds of what it heard
---@return string
function Recognizer:text(from)
	local result = self.api.SherpaOnnxGetOnlineStreamResult(self.handle, self.stream)
	local text = ""
	if from == nil or result.times == nil then
		text = ffi.string(result.text)
	else
		-- A piece with a space in front starts a word.
		for at = 0, result.count - 1 do
			if result.times[at] > from and result.pieces[at][0] == 32 then
				for index = at, result.count - 1 do text ..= ffi.string(result.pieces[index]) end
				text = text:sub(2)
				break
			end
		end
	end
	self.api.SherpaOnnxDestroyOnlineRecognizerResult(result)
	return text
end

---@return boolean
function Recognizer:isEnd()
	return self.api.SherpaOnnxOnlineStreamIsEndpoint(self.handle, self.stream) ~= 0
end

--- Gets out the last words, which it still waits to be sure about.
function Recognizer:finish()
	local silence = ffi.new("float[?]", speech.RATE)
	for at = 0, speech.RATE - 1 do silence[at] = (math.random() - 0.5) * 0.001 end
	self:hear(silence, speech.RATE)
end

function Recognizer:close()
	if self.stream ~= nil then self.api.SherpaOnnxDestroyOnlineStream(self.stream) end
	if self.handle ~= nil then self.api.SherpaOnnxDestroyOnlineRecognizer(self.handle) end
	self.stream, self.handle = nil, nil
end

---@class beat.voice.Spotter
---@field private api ffi.namespace*
---@field private handle ffi.cdata*?
---@field private stream ffi.cdata*?
local Spotter = {}
Spotter.__index = Spotter

--- Listens for a few words only, which takes little.
---@param dir string
---@param phrases string[]
---@param threshold number # Lower hears more, also what was not said
---@param score number?
---@return beat.voice.Spotter?
---@return string? err
function speech.spotter(dir, phrases, threshold, score)
	local tokens = assert(io.open(dir .. "/speech/tokens.txt", "rb"))
	local keywords, err = wake.keywords(tokens:read("*a"), phrases)
	tokens:close()
	if keywords == nil then return nil, err end
	local api = speech.load(dir)
	local config = ffi.new("beat_voice_spotter_config")
	local anchors = describe(config.model, dir .. "/speech", 1)
	config.keywords_buf, config.keywords_buf_size = keywords, #keywords
	config.max_active_paths, config.num_trailing_blanks = 4, 1
	config.keywords_score, config.keywords_threshold = score or 1.5, threshold
	local handle = api.SherpaOnnxCreateKeywordSpotter(config)
	if handle == nil or #anchors == 0 then return nil, "The model for the wake word could not be loaded" end
	return setmetatable({ api = api, handle = handle, stream = api.SherpaOnnxCreateKeywordStream(handle) }, Spotter)
end

---@param samples ffi.cdata*
---@param count number
---@return boolean # Whether one of them was said
function Spotter:hear(samples, count)
	local api, handle, stream = self.api, self.handle, self.stream
	api.SherpaOnnxOnlineStreamAcceptWaveform(stream, speech.RATE, samples, count)
	local isHeard = false
	while api.SherpaOnnxIsKeywordStreamReady(handle, stream) ~= 0 do
		api.SherpaOnnxDecodeKeywordStream(handle, stream)
		local result = api.SherpaOnnxGetKeywordResult(handle, stream)
		if result.keyword ~= nil and result.keyword[0] ~= 0 then
			isHeard = true
			api.SherpaOnnxResetKeywordStream(handle, stream)
		end
		api.SherpaOnnxDestroyKeywordResult(result)
	end
	return isHeard
end

--- Gets out what it still waits to be sure about.
---@return boolean # Whether that was one of them
function Spotter:hearSilence() return self:hear(ffi.new("float[?]", speech.RATE), speech.RATE) end

function Spotter:close()
	if self.stream ~= nil then self.api.SherpaOnnxDestroyOnlineStream(self.stream) end
	if self.handle ~= nil then self.api.SherpaOnnxDestroyKeywordSpotter(self.handle) end
	self.stream, self.handle = nil, nil
end

return speech
