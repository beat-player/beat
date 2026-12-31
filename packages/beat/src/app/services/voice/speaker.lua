-- Turns answers into sound, with a model as well.
local ffi = require("ffi")
local speech = require("beat.app.services.voice.speech")

ffi.cdef([[
	typedef struct {
		struct { const char *model, *lexicon, *tokens, *data_dir; float noise_scale, noise_scale_w, length_scale; const char *dict_dir; } vits;
		int32_t num_threads, debug;
		const char *provider;
		struct { const char *acoustic_model, *vocoder, *lexicon, *tokens, *data_dir; float noise_scale, length_scale; const char *dict_dir; } matcha;
		struct { const char *model, *voices, *tokens, *data_dir; float length_scale; const char *dict_dir, *lexicon, *lang; } kokoro;
		struct { const char *model, *voices, *tokens, *data_dir; float length_scale; } kitten;
		struct { const char *tokens, *encoder, *decoder, *vocoder, *data_dir, *lexicon; float feat_scale, t_shift, target_rms, guidance_scale; } zipvoice;
		struct { const char *lm_flow, *lm_main, *encoder, *decoder, *text_conditioner, *vocab_json, *token_scores_json; int32_t voice_embedding_cache_capacity; } pocket;
		struct { const char *duration_predictor, *text_encoder, *vector_estimator, *vocoder, *tts_json, *unicode_indexer, *voice_style; } supertonic;
		const char *rule_fsts;
		int32_t max_num_sentences;
		const char *rule_fars;
		float silence_scale;
	} beat_voice_speaker_config;

	typedef struct { const float *samples; int32_t n, sample_rate; } beat_voice_sound;

	const void *SherpaOnnxCreateOfflineTts(const beat_voice_speaker_config *config);
	void SherpaOnnxDestroyOfflineTts(const void *speaker);
	const beat_voice_sound *SherpaOnnxOfflineTtsGenerate(const void *speaker, const char *text, int32_t voice, float speed);
	void SherpaOnnxDestroyOfflineTtsGeneratedAudio(const beat_voice_sound *sound);
]])

---@class beat.voice.Speaker
---@field private api ffi.namespace*
---@field private handle ffi.cdata*?
local Speaker = {}
Speaker.__index = Speaker

---@param dir string
---@return beat.voice.Speaker?
---@return string? err
function Speaker.new(dir)
	local api = speech.load(dir)
	local config = ffi.new("beat_voice_speaker_config")
	local folder = dir .. "/speak"
	local anchors = { folder .. "/model.onnx", folder .. "/voices.bin", folder .. "/tokens.txt", folder .. "/espeak-ng-data", "cpu" }
	local kitten = config.kitten
	kitten.model, kitten.voices, kitten.tokens, kitten.data_dir = unpack(anchors, 1, 4)
	kitten.length_scale = 1
	config.provider, config.num_threads = anchors[5], 4
	config.max_num_sentences, config.silence_scale = 1, 0.2
	local handle = api.SherpaOnnxCreateOfflineTts(config)
	if handle == nil or #anchors == 0 then return nil, "The voice could not be loaded" end
	return setmetatable({ api = api, handle = handle }, Speaker)
end

---@param text string
---@param voice number
---@param speed number
---@return beat.voice.Sound? # To be given back with `free`
function Speaker:say(text, voice, speed)
	local sound = self.api.SherpaOnnxOfflineTtsGenerate(self.handle, text, voice, speed)
	return sound ~= nil and sound or nil
end

---@param sound beat.voice.Sound
function Speaker:free(sound) self.api.SherpaOnnxDestroyOfflineTtsGeneratedAudio(sound --[[@as ffi.cdata*]]) end

function Speaker:close()
	if self.handle ~= nil then self.api.SherpaOnnxDestroyOfflineTts(self.handle) end
	self.handle = nil
end

---@class beat.voice.Sound: ffi.cdata*
---@field samples ffi.cdata* # const float*, from -1 to 1
---@field n number
---@field sample_rate number

return Speaker
