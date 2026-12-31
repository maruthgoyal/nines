# Voice clips, round 2

The same four lines in each. All but clip 6 are Phonon 31M by Gradium. Clips 1 to 5 use the app's own Core ML files as they are.

- `1-russell-today`: the app now, with the old lines.
- `2-russell-new`: the new lines and a steadier setting.
- `3-maeve-new`, `4-hadley-new`, `5-toby-new`: other voices that come with Phonon, with the new lines.
- `6-training-goal`: a much bigger model, Qwen3-TTS 1.7B, asked for a relaxed trainer. It's the tone training would aim for, not something the phone can run.
- `7-tiny-training-test`: Phonon after two minutes of training towards that tone. It only shows that training works.
- `8-clean-training-test`: Russell after six minutes of training on his own clean takes, picked for being closest to the relaxed tone, at the calmer pace of clip 9.
- `9-russell-calmer`: Russell with no training, with the model's own speed control (`duration_delta`) at 0.5.

No voice here copies a real person.
