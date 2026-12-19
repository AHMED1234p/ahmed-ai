# AHMED AI — Offline Flutter prototype

## Selected local model
- Repository: `ggml-org/Qwen3-1.7B-GGUF`
- Quantization: `Q4_K_M`
- Approximate weight-file size: 1.28 GB (varies by repository revision)
- Initial context setting: 2048 tokens, intentionally conservative for a phone.

Qwen3-1.7B is a compact multilingual assistant model, including Arabic support. It is not
equivalent to a large hosted ChatGPT model. Verify the model card and license before distribution.

## Runtime
The prototype uses Flutter and the third-party `llm_llamacpp` package as a llama.cpp
integration for local GGUF inference. Review the package source, API compatibility, license,
native binaries and build pipeline before shipping.

## Run
1. Install Flutter SDK, Android Studio and Android SDK/NDK.
2. Clone this repository.
3. Run `flutter pub get` while online.
4. Run `flutter run` on a physical Android ARM64 device.
5. Open Settings in AHMED AI and choose “Download and prepare model”.
6. Wait for download and model loading to finish.
7. Enable airplane mode and test a new conversation.

## Important status
- This is an integration prototype; it has NOT been built or tested on the target Tecno phone.
- Download progress UI, checksum verification, resume support, model deletion and persistent
  chat history are not implemented yet.
- CPU inference is the safe baseline. GPU/Vulkan offload requires device-specific validation.
- Confirm physical RAM in Android settings; extended/virtual RAM is not equivalent to physical RAM.
- The initial context is 2K to limit memory use. Increase only after measuring memory and heat.
- The first model download requires internet; generation is intended to work offline afterwards.
