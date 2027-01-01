# Voice clips, round 2

The same four lines in each. Clips 6, 10, 11 and 12 are other models. The rest are Phonon 31M by Gradium. Clips 1 to 5 use the app's own Core ML files as they are.

- `1-russell-today`: the app now, with the old lines.
- `2-russell-new`: the new lines and a steadier setting.
- `3-maeve-new`, `4-hadley-new`, `5-toby-new`: other voices that come with Phonon, with the new lines.
- `6-training-goal`: a much bigger model, Qwen3-TTS 1.7B, asked for a relaxed trainer. It's the tone training would aim for, not something the phone can run.
- `7-tiny-training-test`: Phonon after two minutes of training towards that tone. It only shows that training works.
- `8-clean-training-test`: Russell after six minutes of training on his own clean takes, picked for being closest to the relaxed tone, at the calmer pace of clip 9.
- `9-russell-calmer`: Russell with no training, with the model's own speed control (`duration_delta`) at 0.5.
- `10-kokoro-fenrir`: Kokoro 82M by hexgrad, its voice Fenrir, made with Core ML and no graphics chip. Pronunciation by eSpeak NG, which the app couldn't use.
- `11-supertonic-m1`: Supertonic 3 by Supertone, its voice M1.
- `12-fenrir-in-app`: Fenrir again, made by the app's own code. Pronunciation is hexgrad's Misaki dictionary (Apache-2.0) instead of eSpeak.

Every voice here is one that comes built into its model.
