# Sub-beat timing

For players. When within a beat your press lands, and the few things that run
on the clock rather than on the beat: trap fuses and the stairs. These hold
on any song, however fast its beat: what depends on the beat is given in
beats, and the rest in seconds of a song played at its normal speed
([tempo.md](./tempo.md)).

## Pressing within a beat

* One press per beat always counts, wherever it falls between two beats.
* Once a press has counted for a beat, another press up to 0.25 of a beat
  after that beat is a missed beat: you do not act. From 0.7 of a beat after
  it, the press counts for the next beat.

## Trap fuses

A spike trap ([traps.md](./traps.md#spikes)) strikes 0.2 s after you land on
it, wherever in the beat you stepped. A trapdoor has the same fuse, and so
does a travel rune ([secret-shops.md](./secret-shops.md#the-travel-rune)):
it sends you 0.2 s after you land.

* Acting during the fuse springs the trap at once, and it still gets you:
  stepping back off spikes still costs 4, and stepping off a trapdoor still
  drops you.
* Eating food or casting the heal spell (`SpellHeal`) during the fuse blocks
  the spikes: each makes you invincible for a beat, and that takes hold
  before the spikes strike. The heal spell works even on cooldown, so the
  spikes cost you the cast's net 1 health instead of 4.
* To fit that press inside the fuse, make it count for the next beat, 0.7
  of a beat after the beat, and step onto the trap about 0.13 s before it.
  Stepped on the beat on 1-1, the spikes strike before the press.

## The stairs

Stepping onto unlocked stairs ([stairs-and-levels.md](./stairs-and-levels.md))
ends the level 0.6 s later, wherever in the beat you stepped.

* Nothing hurts you in those 0.6 s.
* The heal spell cast up to about 0.4 s after the step heals you for free,
  even on cooldown, when it would cost 1 health. The cast must count for a
  beat after the step's ([Pressing within a beat](#pressing-within-a-beat)),
  so cast it about 0.37 s after a step on the beat. A press 0.5 s after the
  step does nothing.
