# Test steps send raw inputs

A test drives the player with raw inputs, one **Step** per input
(`left`, `bomb`, `spell1`), and checks what happened with
separate expectation steps. The framework offers no intent steps such
as `dig.left`, `attack.left` or `move.left` that send an input and also
assert what it did.

The game itself has no such intents. It takes a direction and decides what
that direction becomes, so an intent step can only assert the outcome it
expects, and some items and enemies break every outcome it could assert:

* **The wall is gone** after `dig.left`: a pickaxe-type shovel takes several
  attempts to dig the higher tiers of wall.
* **The player stayed put** after `dig.left`: an enemy that shoves the player
  aside right after the dig, such as a shove monster, moves the player
  anyway.
* **A dig and a move are separate outcomes**: the Shovel of Courage and the
  Miner's Cap dig and move in a single action.

An intent step that tries to handle every such case grows a model of the
game's rules inside the framework, and that model is wrong wherever it falls
behind the game. A raw input asserts nothing, so it never needs that model,
and the test spells out in its expectations exactly what it means to claim.

## Considered options

* **Intent steps that send the input and check the action's
  `Action.Result`** (`MOVE`, `DIG`, `ATTACK`). Rejected: an action can do
  more than its one result says (a dig that also moves), and a result says
  nothing about what follows it in the same turn, such as a shove.
