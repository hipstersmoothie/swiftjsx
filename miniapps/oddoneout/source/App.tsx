// Odd One Out: a party game for phones in the same room. Everyone gets the
// same secret word, except one player who gets a close cousin (and doesn't
// know it). Take turns giving a one-word clue, then vote on who's odd.
//
// The room: `useRoom` joins the invite this gadget was opened with, or starts
// one. Lasting things are shared state (profiles, the round, scores); quick
// things are messages (votes as they're cast, emoji reactions).
import { useEffect, useState, type ReactNode } from "react";
import {
  ScrollView, VStack, HStack, ZStack, Text, Image, Button, ShareLink, ProgressView, Spacer, Circle, TextField, LazyVGrid,
  MeshGradient, ParticleView, Sheet, Navigator, Screen, ToolbarItem,
  useRoom, useSharedState, useRoomMessages, usePersistentState, withAnimation, celebrate, haptic, playHaptics, playSound, playNotes,
  type Room,
} from "swiftjsx";
import { LOBBY, AVATARS, newRound, mostVoted, randomName, type Profile, type Round } from "./game";

export default function App() {
  const [profile, setProfile] = usePersistentState<Profile>("profile", { name: "", emoji: "" });
  const [attempt, setAttempt] = useState(0);
  useEffect(() => {
    if (!profile.name) setProfile({ name: randomName(), emoji: AVATARS[Math.floor(Math.random() * AVATARS.length)] });
  }, [profile.name]);
  return (
    <ZStack preferredColorScheme="dark">
      <MeshGradient columns={3} rows={3} animated speed={0.4}
        colors={["#1e1b4b", "#4c1d95", "#0f172a", "#701a75", "#312e81", "#4c1d95", "#0f172a", "#831843", "#1e1b4b"]} ignoresSafeArea />
      {profile.name ? <Game key={attempt} profile={profile} setProfile={setProfile} onRetry={() => setAttempt(attempt + 1)} /> : <ProgressView />}
    </ZStack>
  );
}

function Game({ profile, setProfile, onRetry }: { profile: Profile; setProfile: (p: Profile) => void; onRetry: () => void }) {
  const room = useRoom({ name: profile.name });
  const [profiles, setProfiles] = useSharedState<Record<string, Profile>>(room, "profiles", {});
  const [round, setRound] = useSharedState<Round>(room, "round", LOBBY);
  const [scores, setScores] = useSharedState<Record<string, number>>(room, "scores", {});
  const [votes, setVotes] = useState<Record<string, string>>({});
  const [burst, setBurst] = useState({ n: 0, emoji: "🎉" });
  const [editing, setEditing] = useState(false);
  const me = room.me;

  // Everyone keeps their own profile in the shared map (re-adding it if a
  // simultaneous write from someone else dropped it).
  useEffect(() => {
    if (!me) return;
    const mine = profiles[me];
    if (mine?.name !== profile.name || mine?.emoji !== profile.emoji) setProfiles((all) => ({ ...all, [me]: profile }));
  }, [me, profiles, profile]);

  useEffect(() => setVotes({}), [round.n]);

  useRoomMessages(room, (data, from) => {
    if (typeof data?.emoji === "string") {
      setBurst((b) => ({ n: b.n + 1, emoji: data.emoji }));
      playSound("pop", { pitch: 0.9 + Math.random() * 0.3 });
    }
    if (typeof data?.vote === "string" && data.round === round.n) setVotes((v) => ({ ...v, [from.id]: data.vote }));
  });

  // Until the room is open, "you" stands in for your id.
  const self = me ?? "you";
  const present = [self, ...room.peers.map((p) => p.id)];
  const nameOf = (id: string) => (id === self ? profile.name : profiles[id]?.name ?? room.peers.find((p) => p.id === id)?.name ?? "Someone");
  const emojiOf = (id: string) => (id === self ? profile.emoji : profiles[id]?.emoji ?? "🙂");

  // When every player still here has voted, the round's host reveals.
  const voters = round.order.filter((id) => present.includes(id));
  const allVoted = round.phase === "vote" && voters.length > 0 && voters.every((id) => votes[id]);
  const hostHere = present.includes(round.host);
  const iReveal = me != null && (me === round.host || (!hostHere && me === [...present].sort()[0]));
  useEffect(() => {
    if (!allVoted || !iReveal) return;
    const suspect = mostVoted(votes);
    const caught = suspect === round.odd;
    setRound({ ...round, phase: "reveal", caught, votes });
    const next = { ...scores };
    for (const [voter, pick] of Object.entries(votes)) if (pick === round.odd && voter !== round.odd) next[voter] = (next[voter] ?? 0) + 1;
    if (!caught) next[round.odd] = (next[round.odd] ?? 0) + 2;
    setScores(next);
  }, [allVoted, iReveal]);

  const start = () => {
    if (!me) return;
    setRound(newRound(round, present, me));
    void playHaptics("dice");
    playNotes([{ note: "C5" }, { note: "G5", time: 0.1 }], { instrument: "marimba" });
  };

  const react = (emoji: string) => {
    setBurst((b) => ({ n: b.n + 1, emoji }));
    void room.send({ emoji });
    haptic("light");
  };

  if (room.status === "error") {
    return (
      <Panel padded>
        <Image systemName="wifi.exclamationmark" font={{ size: 44 }} foregroundStyle="#f0abfc" />
        <Text font="title3" fontWeight="bold" foregroundStyle="white">Couldn't open a room</Text>
        <Text foregroundStyle="white/70" textAlignment="center">{room.error ?? "Something went wrong."}</Text>
        <Button title="Try again" buttonStyle="borderedProminent" tint="purple" onPress={onRetry} />
      </Panel>
    );
  }
  const inRound = me != null && round.phase !== "lobby" && round.order.includes(me);

  return (
    <ZStack>
      <ScrollView>
        <VStack spacing={18} padding={20}>
          <HStack>
            <VStack alignment="leading" spacing={2}>
              <Text font={{ size: 32, weight: "black", design: "rounded" }} foregroundStyle={{ gradient: ["#f0abfc", "#a5b4fc"] }}
                textEffect={{ type: "wave", amount: 0.5, speed: 0.7 }}>Odd One Out</Text>
              <Text font="footnote" foregroundStyle="white/60" textEffect={me ? undefined : { type: "shimmer" }}>
                {!me ? "Opening a room…" : room.peers.length ? `${present.length} players in the room` : "Waiting for friends to join…"}
              </Text>
            </VStack>
            <Spacer />
            <Button onPress={() => setEditing(true)} pressedScale={0.9}>
              <Bubble emoji={profile.emoji} size={48} ring />
            </Button>
          </HStack>

          {round.phase === "lobby" || !inRound ? (
            <Lobby room={room} present={present} me={self} nameOf={nameOf} emojiOf={emojiOf} scores={scores}
              midRound={round.phase !== "lobby"} onStart={start} />
          ) : round.phase === "clues" ? (
            <Clues round={round} me={self} nameOf={nameOf} emojiOf={emojiOf} present={present}
              onVote={() => setRound({ ...round, phase: "vote" })} />
          ) : round.phase === "vote" ? (
            <Vote round={round} me={self} votes={votes} voters={voters} nameOf={nameOf} emojiOf={emojiOf}
              onVote={(suspect) => {
                setVotes((v) => ({ ...v, [self]: suspect }));
                void room.send({ vote: suspect, round: round.n });
                haptic("rigid");
              }} />
          ) : (
            <Reveal key={round.n} round={round} me={self} nameOf={nameOf} emojiOf={emojiOf} scores={scores} onNext={start} />
          )}

          <HStack spacing={10} padding={10} background="white/8" cornerRadius="capsule">
            {["👏", "😂", "🤔", "😱", "🔥", "🫣"].map((emoji) => (
              <Button key={emoji} onPress={() => react(emoji)} pressedScale={0.8}>
                <Text font={{ size: 28 }}>{emoji}</Text>
              </Button>
            ))}
          </HStack>
        </VStack>
      </ScrollView>
      <ParticleView emoji={burst.emoji} burst={burst.n === 0 ? 0 : 14 + (burst.n % 2)} origin="bottom" size={34} speed={1.4}
        allowsHitTesting={false} ignoresSafeArea />
      <Sheet isPresented={editing} onDismiss={() => setEditing(false)} detents={["medium"]}>
        <ProfileEditor profile={profile} onSave={(p) => { setProfile(p); setEditing(false); }} />
      </Sheet>
    </ZStack>
  );
}

function Lobby({ room, present, me, nameOf, emojiOf, scores, midRound, onStart }: {
  room: Room; present: string[]; me: string; nameOf: (id: string) => string; emojiOf: (id: string) => string;
  scores: Record<string, number>; midRound: boolean; onStart: () => void;
}) {
  const enough = present.length >= 3;
  return (
    <VStack spacing={18}>
      <Panel>
        <LazyVGrid columns={3} spacing={16}>
          {present.map((id) => (
            <VStack key={id} spacing={6} initial={{ opacity: 0, scale: 0.6 }} initialAnimation="bouncy">
              <Bubble emoji={emojiOf(id)} size={64} ring={id === me} />
              <Text font="caption" fontWeight="semibold" foregroundStyle="white" lineLimit={1}>{id === me ? "You" : nameOf(id)}</Text>
              {scores[id] ? <Text font="caption2" foregroundStyle="#fde047">{`★ ${scores[id]}`}</Text> : null}
            </VStack>
          ))}
          {present.length < 3 ? (
            <VStack spacing={6}>
              <ZStack frame={{ width: 64, height: 64 }}>
                <Circle stroke="white/35" lineWidth={2} dash={[5, 5]} />
                <Image systemName="plus" foregroundStyle="white/50" font="title2" />
              </ZStack>
              <Text font="caption" foregroundStyle="white/50">Waiting…</Text>
            </VStack>
          ) : null}
        </LazyVGrid>
      </Panel>

      {!room.invite ? (
        <HStack spacing={12} padding={16} frame={{ maxWidth: "infinity" }} background="white/10" cornerRadius={20}>
          <ProgressView tint="white" />
          <Text font="subheadline" foregroundStyle="white/80">Getting your invite link…</Text>
          <Spacer />
        </HStack>
      ) : (
        <ShareLink url={room.invite} message="Come play Odd One Out with us!">
          <HStack spacing={12} padding={16} frame={{ maxWidth: "infinity" }} background="white" cornerRadius={20}>
            <Image systemName="person.badge.plus" font="title2" foregroundStyle="#7c3aed" />
            <VStack alignment="leading" spacing={2}>
              <Text font="headline" foregroundStyle="#4c1d95">Invite friends</Text>
              <Text font="caption" foregroundStyle="#6b21a8">Send the link to everyone in the room</Text>
            </VStack>
            <Spacer />
            <Image systemName="square.and.arrow.up" foregroundStyle="#7c3aed" />
          </HStack>
        </ShareLink>
      )}

      <Panel>
        <Text font="headline" foregroundStyle="white" frame={{ maxWidth: "infinity", alignment: "leading" }}>How to play</Text>
        <Rule n={1} text="Everyone gets the same secret word, except one player, who gets a close cousin. They won't know they're odd." />
        <Rule n={2} text="Take turns saying one word about your word. Too obvious helps the odd one; too vague looks suspicious." />
        <Rule n={3} text="Vote. Catch the odd one and you score; if they get away, they score double." />
      </Panel>

      {midRound ? (
        <Text font="footnote" foregroundStyle="white/70" textAlignment="center">A round is going on: you'll be dealt in next time.</Text>
      ) : (
        <Button onPress={onStart} disabled={present.length < 2 || !room.me} pressedScale={0.95}>
          <HStack spacing={8} padding={{ vertical: 16 }} frame={{ maxWidth: "infinity" }}
            background={present.length < 2 ? { gradient: ["#6b7280", "#4b5563"] } : { gradient: ["#ec4899", "#8b5cf6"] }} cornerRadius={20}>
            <Image systemName="play.fill" foregroundStyle="white" />
            <Text font="headline" foregroundStyle="white">
              {present.length < 2 ? "Waiting for players" : enough ? "Deal the words" : "Deal (best with 3 or more)"}
            </Text>
          </HStack>
        </Button>
      )}
    </VStack>
  );
}

function Clues({ round, me, nameOf, emojiOf, present, onVote }: {
  round: Round; me: string; nameOf: (id: string) => string; emojiOf: (id: string) => string; present: string[]; onVote: () => void;
}) {
  const [peek, setPeek] = useState(false);
  const word = me === round.odd ? round.oddWord : round.word;
  return (
    <VStack spacing={18}>
      <Text font="subheadline" foregroundStyle="white/70">{`Round ${round.n} · Category: ${round.category}`}</Text>
      <ZStack frame={{ maxWidth: "infinity", height: 200 }}
        onPressIn={() => { setPeek(true); haptic("soft"); }} onPressOut={() => setPeek(false)}
        rotation3D={{ degrees: peek ? 180 : 0, axis: { y: 1 }, perspective: 0.6 }} animation={{ type: "spring", duration: 0.45 }}>
        <VStack spacing={10} frame={{ maxWidth: "infinity", maxHeight: "infinity" }} cornerRadius={26}
          background={{ gradient: ["#7c3aed", "#db2777"], start: "topLeading", end: "bottomTrailing" }}
          effect={{ type: "shine", duration: 2.5 }} opacity={peek ? 0 : 1}>
          <Image systemName="hand.tap.fill" font={{ size: 36 }} foregroundStyle="white" symbolEffect={{ type: "pulse", active: true }} />
          <Text font="headline" foregroundStyle="white">Hold to see your word</Text>
          <Text font="caption" foregroundStyle="white/70">Keep your screen to yourself</Text>
        </VStack>
        <VStack spacing={6} frame={{ maxWidth: "infinity", maxHeight: "infinity" }} cornerRadius={26} background="white"
          rotation3D={{ degrees: 180, axis: { y: 1 } }} opacity={peek ? 1 : 0}>
          <Text font="caption" fontWeight="bold" foregroundStyle="#7c3aed">YOUR WORD</Text>
          <Text font={{ size: 40, weight: "black", design: "rounded" }} foregroundStyle="#1e1b4b" minimumScaleFactor={0.5} lineLimit={1}
            padding={{ horizontal: 16 }}>{word}</Text>
        </VStack>
      </ZStack>

      <Panel>
        <Text font="headline" foregroundStyle="white">Clue order</Text>
        {round.order.filter((id) => present.includes(id)).map((id, i) => (
          <HStack key={id} spacing={12}>
            <Text font="headline" foregroundStyle="#f0abfc" monospacedDigit frame={{ width: 22 }}>{String(i + 1)}</Text>
            <Bubble emoji={emojiOf(id)} size={34} />
            <Text foregroundStyle="white">{id === me ? `${nameOf(id)} (you)` : nameOf(id)}</Text>
            <Spacer />
          </HStack>
        ))}
        <Text font="footnote" foregroundStyle="white/60">Each say one word about your word, out loud, in this order. Go around twice if you like.</Text>
      </Panel>
      <Button onPress={onVote} pressedScale={0.95}>
        <Text font="headline" foregroundStyle="white" padding={{ vertical: 16 }} frame={{ maxWidth: "infinity" }}
          background={{ gradient: ["#ec4899", "#8b5cf6"] }} cornerRadius={20}>Everyone's given a clue: vote</Text>
      </Button>
    </VStack>
  );
}

function Vote({ round, me, votes, voters, nameOf, emojiOf, onVote }: {
  round: Round; me: string; votes: Record<string, string>; voters: string[]; nameOf: (id: string) => string; emojiOf: (id: string) => string;
  onVote: (suspect: string) => void;
}) {
  const mine = votes[me];
  useEffect(() => void playHaptics("heartbeat"), []);
  return (
    <VStack spacing={18}>
      <Text font="title2" fontWeight="bold" foregroundStyle="white" textAlignment="center">Who has a different word?</Text>
      <LazyVGrid columns={2} spacing={12}>
        {voters.filter((id) => id !== me).map((id) => (
          <Button key={id} onPress={() => onVote(id)} pressedScale={0.94}>
            <VStack spacing={8} padding={14} frame={{ maxWidth: "infinity" }} cornerRadius={20}
              background={mine === id ? { gradient: ["#ec4899", "#8b5cf6"] } : "white/10"}
              border={{ color: mine === id ? "white" : "white/15", width: mine === id ? 2 : 1 }}>
              <Bubble emoji={emojiOf(id)} size={56} />
              <Text font="subheadline" fontWeight="semibold" foregroundStyle="white" lineLimit={1}>{nameOf(id)}</Text>
            </VStack>
          </Button>
        ))}
      </LazyVGrid>
      <Panel>
        <Text font="subheadline" foregroundStyle="white/80">{`${voters.filter((id) => votes[id]).length} of ${voters.length} have voted`}</Text>
        <HStack spacing={8}>
          {voters.map((id) => (
            <ZStack key={id}>
              <Bubble emoji={emojiOf(id)} size={36} />
              {votes[id] ? (
                <Image systemName="checkmark.circle.fill" foregroundStyle="#4ade80" offset={{ x: 13, y: 13 }}
                  initial={{ scale: 0 }} initialAnimation="bouncy" />
              ) : null}
            </ZStack>
          ))}
        </HStack>
      </Panel>
    </VStack>
  );
}

function Reveal({ round, me, nameOf, emojiOf, scores, onNext }: {
  round: Round; me: string; nameOf: (id: string) => string; emojiOf: (id: string) => string; scores: Record<string, number>; onNext: () => void;
}) {
  const [shown, setShown] = useState(false);
  const iAmOdd = me === round.odd;
  useEffect(() => {
    void playHaptics("drumroll");
    const timer = setTimeout(() => {
      withAnimation({ type: "spring", duration: 0.6, bounce: 0.35 }, () => setShown(true));
      const won = iAmOdd ? !round.caught : round.caught;
      if (won) {
        celebrate(iAmOdd ? "fireworks" : "confetti");
        playNotes([{ note: "C5" }, { note: "E5", time: 0.1 }, { note: "G5", time: 0.2 }, { note: "C6", time: 0.3, duration: 0.6 }], { instrument: "bell" });
      } else {
        playNotes([{ note: "E4" }, { note: "C4", time: 0.2, duration: 0.6 }], { instrument: "marimba" });
      }
    }, 1600);
    return () => clearTimeout(timer);
  }, []);
  const ranked = Object.entries(scores).sort((a, b) => b[1] - a[1]);
  return (
    <VStack spacing={18}>
      {!shown ? (
        <Panel>
          <Text font="title3" fontWeight="bold" foregroundStyle="white" textEffect={{ type: "jitter", amount: 0.6 }}>And the odd one was…</Text>
          <HStack spacing={10}>
            {round.order.map((id) => <Bubble key={id} emoji={emojiOf(id)} size={44} matchedId={`who-${id}`} />)}
          </HStack>
        </Panel>
      ) : (
        <Panel>
          <Bubble emoji={emojiOf(round.odd)} size={110} ring matchedId={`who-${round.odd}`} />
          <Text font="title2" fontWeight="black" foregroundStyle="white" textAlignment="center">
            {iAmOdd ? "You were the odd one!" : `${nameOf(round.odd)} was the odd one!`}
          </Text>
          <Text font="title3" fontWeight="bold" textEffect={{ type: "rainbow" }}>
            {round.caught ? "Caught!" : "Got away with it!"}
          </Text>
          <HStack spacing={12}>
            <WordTag label="Everyone" word={round.word} />
            <WordTag label={iAmOdd ? "You" : nameOf(round.odd)} word={round.oddWord} odd />
          </HStack>
        </Panel>
      )}
      {shown && ranked.length ? (
        <Panel>
          <Text font="headline" foregroundStyle="white">Scores</Text>
          {ranked.map(([id, score], i) => (
            <HStack key={id} spacing={10}>
              <Text foregroundStyle="white/60" monospacedDigit frame={{ width: 20 }}>{String(i + 1)}</Text>
              <Bubble emoji={emojiOf(id)} size={30} />
              <Text foregroundStyle="white">{id === me ? "You" : nameOf(id)}</Text>
              <Spacer />
              <Text font="headline" foregroundStyle="#fde047" monospacedDigit contentTransition="numericText">{String(score)}</Text>
            </HStack>
          ))}
        </Panel>
      ) : null}
      {shown ? (
        <Button onPress={onNext} pressedScale={0.95}>
          <Text font="headline" foregroundStyle="white" padding={{ vertical: 16 }} frame={{ maxWidth: "infinity" }}
            background={{ gradient: ["#ec4899", "#8b5cf6"] }} cornerRadius={20}>Next round</Text>
        </Button>
      ) : null}
    </VStack>
  );
}

function WordTag({ label, word, odd = false }: { label: string; word: string; odd?: boolean }) {
  return (
    <VStack spacing={4} padding={12} frame={{ maxWidth: "infinity" }} background={odd ? "#f0abfc" : "white/12"} cornerRadius={16}>
      <Text font="caption" fontWeight="bold" foregroundStyle={odd ? "#701a75" : "white/70"} lineLimit={1}>{label}</Text>
      <Text font="headline" foregroundStyle={odd ? "#3b0764" : "white"} lineLimit={1} minimumScaleFactor={0.6}>{word}</Text>
    </VStack>
  );
}

function ProfileEditor({ profile, onSave }: { profile: Profile; onSave: (p: Profile) => void }) {
  const [name, setName] = useState(profile.name);
  const [emoji, setEmoji] = useState(profile.emoji);
  return (
    <Navigator>
      <Screen title="You" titleDisplayMode="inline">
        <VStack spacing={18} padding={20}>
          <Bubble emoji={emoji} size={84} ring />
          <TextField value={name} onChange={setName} placeholder="Your name" padding={12} background="tertiarySystemFill" cornerRadius={12} />
          <LazyVGrid columns={6} spacing={10}>
            {AVATARS.map((a) => (
              <Button key={a} onPress={() => { setEmoji(a); haptic("selection"); }}>
                <Text font={{ size: 30 }} padding={4} background={a === emoji ? "purple/30" : "clear"} cornerRadius={12}>{a}</Text>
              </Button>
            ))}
          </LazyVGrid>
          <Spacer />
        </VStack>
        <ToolbarItem placement="confirmationAction">
          <Button title="Done" disabled={!name.trim()} onPress={() => onSave({ name: name.trim().slice(0, 24), emoji })} />
        </ToolbarItem>
      </Screen>
    </Navigator>
  );
}

function Bubble({ emoji, size, ring = false, matchedId }: { emoji: string; size: number; ring?: boolean; matchedId?: string }) {
  return (
    <Text font={{ size: size * 0.55 }} frame={{ width: size, height: size }} background="white/15" cornerRadius="capsule"
      border={ring ? { color: "#f0abfc", width: 3 } : undefined} matchedId={matchedId}>{emoji}</Text>
  );
}

function Rule({ n, text }: { n: number; text: string }) {
  return (
    <HStack spacing={10} alignment="top" frame={{ maxWidth: "infinity", alignment: "leading" }}>
      <Text font="caption" fontWeight="black" foregroundStyle="#1e1b4b" frame={{ width: 22, height: 22 }} background="#f0abfc" cornerRadius="capsule">{String(n)}</Text>
      <Text font="subheadline" foregroundStyle="white/80">{text}</Text>
    </HStack>
  );
}

function Panel({ children, padded = false }: { children: ReactNode; padded?: boolean }) {
  const panel = (
    <VStack spacing={14} padding={18} frame={{ maxWidth: "infinity" }} background="ultraThinMaterial" cornerRadius={24} colorScheme="dark">
      {children}
    </VStack>
  );
  return padded ? <VStack padding={24}>{panel}</VStack> : panel;
}
