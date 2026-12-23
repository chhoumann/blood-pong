# Pong

![Pong](screenshots/late-match.png)

The 1972 machine, in [Blood](https://github.com/anomalyco/blood) 0.0.19. macOS, Apple Silicon.

```sh
blood run
```

| | Player 1 | Player 2 |
|---|---|---|
| Turn the knob | W S or mouse | ↑ ↓ |

Space or a click serves, pauses and resumes. The machine plays whichever knob you leave alone, so two people can play too. First to 11.

## What is real

The rules, picture and sounds follow the original circuit board, as worked out by [Stephen Edwards](http://www.cs.columbia.edu/~sedwards/papers/edwards2012reconstructing.pdf) and [Hugo Holden](https://www.pong-story.com/LAWN_TENNIS.pdf):

- Each eighth of a paddle returns the ball at its own angle, and the ball speeds up at the 4th and 12th return.
- The paddles stop short of the top and bottom. Al Alcorn kept that flaw because it ends rallies.
- The score has no top bar on its 6 and no bottom bar on its 9, and is dimmer than the ball.
- The sounds are the scan line rate divided by 32 and by 64: 491 Hz off a paddle, 246 Hz for a wall or a point.
- The ball moves smoothly at your display's rate. The board moved it 60 times a second.

## Code

| | |
|---|---|
| `src/game.blood` | The board's rules |
| `src/signal.blood` | The video signal: every box the beam lights |
| `src/machine.blood` | The computer's hands |
| `src/input.blood` | Yours |
| `src/sound.blood` | The three sounds, and the speaker they come through |
| `src/stage.blood`, `src/view.blood`, `src/main.blood` | The set, the window and its loop |
| `native/tube.metal.inc` | The television: beam, phosphor, glass, and the light it throws |
| `native/cabinet.metal.inc` | The machine's geometry |
| `native/stage.m`, `native/speaker.m` | Metal and Core Audio |
| `plates/` | Path-traces the machine under its lamps into `native/*.heic` |
| `launch/` | Films [the launch video](launch/pong-blood-x.mp4) from a match between two machines |

```sh
blood test
blood check && blood lint src
plates/bake.sh          # after changing the machine or its lighting: about ten minutes
uv run launch/cut.py    # the video, into /tmp/pong-launch: about a minute, needs ffmpeg
```

## License

[MIT](LICENSE)

An unofficial tribute, not affiliated with or endorsed by Atari. Pong is a trademark of Atari.
