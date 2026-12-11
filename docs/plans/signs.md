# Signs: commands from hand joints

Single signs as commands, not translation. Nothing here, and nothing built on it, may say it
understands sign language.

## What is built (this branch)

- `StudioKit/Sources/StudioKit/SignWatch.swift` (`Signs`): hand joints to a 16-step shape,
  dynamic time warping against taught takes, a per-person threshold, a watch with a one-second
  quiet after each sign. STOP is the only command. 22 tests, and they fail when the threshold is
  loosened (checked).
- `DuckStudio/Sources/HandsFreeFace.swift`: while Hands-free is on and a stop sign is taught,
  Apple's Vision hand pose reads the same front-camera frames about 15 times a second, off the
  main thread. A recognised sign goes down the one Stop path, like an open mouth.
- `DuckStudio/Sources/SignTeachSheet.swift`: five takes, each after a visible 3-2-1, with a
  "hand in view" pill. Only joint positions are stored (Application Support/SignBook.json).
- `ml/signs/`: `sign_features.py` (the same shape in Python, with tests) and
  `train_signs.ipynb`, a Colab notebook that reads PopSign v1.0 hands with MediaPipe, trains a
  small classifier and exports Core ML and ONNX.

## Not checked yet

- On a device: that Vision finds hands in ARKit's front-camera frame while face tracking runs,
  and the frame rate holds.
- That MediaPipe and Vision agree on left and right, and that their joint positions are close
  enough for one model to serve both (a fixture of the same pictures through both is the test).
- The notebook on Colab: the cells ran on CPU with fake data; the download, MediaPipe and Core ML
  steps have only run in the notebook's own code, not here.

## Order from here

1. TestFlight: teach a stop sign, use it, in portrait and landscape.
2. Run the notebook on Colab; read the unseen-signer accuracy and the confusion table.
3. Add a "none of these" class before any trained model is used for anything.
4. HearAura Graft Assist and Graft Robotics: the same `Signs` rules, STOP to the software HOLD
   (never a replacement for the hardwired E-stop). Vision Pro: ARKit hand tracking feeds the
   same 21 joints.
5. Deaf signers choose and test the command signs before any of this ships in HearAura.

PopSign v1.0 is CC BY 4.0: a model trained on it ships with a NOTICE credit. Its v1.0 game list
has GO, WAIT, LOOK, UP, DOWN, FINISH, YES, NO, HELLO, and no STOP.
