// Sketchbook: a daily prompt, a shelf of your drawings, and a drawing table.
// Tap a sketch and it grows into a viewer (a matchedId hero transition), with
// Edit (PencilKit, picking up where you left off), Looks (photo filters, then
// save to Photos, export to Files or share) and Delete.
import { useState } from "react";
import {
  Navigator, Screen, ToolbarItem, ScrollView, VStack, HStack, ZStack, Text, Image, Button, Spacer, LazyVGrid, Rectangle,
  Sheet, ConfirmationDialog, ParticleView, MeshGradient, useNavigation, withAnimation, haptic, playHaptics,
} from "swiftjsx";
import { useSketches, prompt, PAPERS, type Sketch } from "./store";
import { Editor } from "./Editor";
import { Looks } from "./Looks";

export default function App() {
  return (
    <Navigator>
      <Shelf />
    </Navigator>
  );
}

function Shelf() {
  const nav = useNavigation();
  const { sketches, remove } = useSketches();
  const [skip, setSkip] = useState(0);
  const [open, setOpen] = useState<Sketch | null>(null);
  const [looks, setLooks] = useState<Sketch | null>(null);
  const [deleting, setDeleting] = useState<Sketch | null>(null);
  const today = prompt(skip);

  const show = (sketch: Sketch | null) => {
    haptic("light");
    withAnimation({ type: "spring", duration: 0.45, bounce: 0.2 }, () => setOpen(sketch));
  };

  return (
    <Screen title="Sketchbook" background="systemGroupedBackground">
      <ZStack>
        <ScrollView>
          <VStack spacing={20} padding={16}>
            <PromptCard text={today} onDraw={() => nav.push(<Editor title={today} />)}
              onSkip={() => { setSkip(skip + 1); void playHaptics("dice"); }} />
            {sketches.length === 0 ? (
              <VStack spacing={10} padding={30}>
                <Image systemName="scribble.variable" font={{ size: 54 }} foregroundStyle={{ gradient: ["orange", "pink"] }}
                  symbolEffect={{ type: "wiggle", value: skip, onAppear: true }} />
                <Text font="headline">Your sketchbook is empty</Text>
                <Text font="subheadline" foregroundStyle="secondary" textAlignment="center">
                  Draw today's prompt, or anything at all. Apple Pencil and fingers both work.
                </Text>
              </VStack>
            ) : (
              <VStack alignment="leading" spacing={12}>
                <Text font="title3" fontWeight="bold">{`${sketches.length} sketch${sketches.length === 1 ? "" : "es"}`}</Text>
                <LazyVGrid columns={2} spacing={14}>
                  {sketches.map((sketch) => (
                    <VStack key={sketch.id} alignment="leading" spacing={6} onTapGesture={() => show(sketch)}>
                      {open?.id === sketch.id ? (
                        <Rectangle fill="clear" frame={{ maxWidth: "infinity" }} aspectRatio={0.75} />
                      ) : (
                        <Image src={sketch.image} contentMode="fill" matchedId={sketch.id} frame={{ maxWidth: "infinity" }} aspectRatio={0.75}
                          cornerRadius={16} shadow={{ radius: 6, y: 3, color: "black/15" }} />
                      )}
                      <Text font="subheadline" fontWeight="semibold" lineLimit={1}>{sketch.title}</Text>
                      <Text font="caption" foregroundStyle="secondary" date={sketch.updatedAt} dateStyle="ago" />
                    </VStack>
                  ))}
                </LazyVGrid>
              </VStack>
            )}
          </VStack>
        </ScrollView>

        {open ? (
          <ZStack frame={{ maxWidth: "infinity", maxHeight: "infinity" }} zIndex={2}>
            <Rectangle fill="black/55" ignoresSafeArea onTapGesture={() => show(null)} transition="opacity" />
            <VStack spacing={16} padding={20}>
              <Image src={open.image} contentMode="fit" matchedId={open.id} cornerRadius={20} shadow={{ radius: 24, y: 10, color: "black/40" }}
                onTapGesture={() => show(null)} />
              <Text font="title3" fontWeight="bold" foregroundStyle="white" textEffect={{ type: "fadeIn", duration: 0.5 }}>{open.title}</Text>
              <HStack spacing={10} transition={{ type: "move", edge: "bottom" }}>
                <Pill icon="pencil.tip.crop.circle" text="Edit" onPress={() => {
                  const sketch = open;
                  setOpen(null);
                  nav.push(<Editor sketch={sketch} title={sketch.title} />);
                }} />
                <Pill icon="camera.filters" text="Looks" onPress={() => setLooks(open)} />
                <Pill icon="trash" text="Delete" tint="red" onPress={() => setDeleting(open)} />
              </HStack>
            </VStack>
          </ZStack>
        ) : null}
      </ZStack>

      <ToolbarItem placement="primaryAction">
        <Button title="New sketch" systemImage="plus" onPress={() => nav.push(<Editor title={`Sketch ${sketches.length + 1}`} />)} />
      </ToolbarItem>

      <Sheet isPresented={looks != null} onDismiss={() => setLooks(null)} detents={["large"]}>
        {looks ? <Looks sketch={looks} onClose={() => setLooks(null)} /> : null}
      </Sheet>
      <ConfirmationDialog isPresented={deleting != null} title={`Delete “${deleting?.title ?? ""}”?`} onDismiss={() => setDeleting(null)}>
        <Button title="Delete sketch" role="destructive" onPress={() => {
          if (deleting) {
            remove(deleting.id);
            haptic("warning");
            show(null);
          }
          setDeleting(null);
        }} />
      </ConfirmationDialog>
    </Screen>
  );
}

function PromptCard({ text, onDraw, onSkip }: { text: string; onDraw: () => void; onSkip: () => void }) {
  return (
    <ZStack frame={{ maxWidth: "infinity", height: 190 }} cornerRadius={26}>
      <MeshGradient columns={3} rows={3} animated speed={0.6}
        colors={["#fb923c", "#f472b6", "#facc15", "#f97316", "#fda4af", "#fb7185", "#fbbf24", "#f472b6", "#c084fc"]} />
      <ParticleView emoji="✏️" birthRate={0.5} size={18} origin="top" />
      <VStack alignment="leading" spacing={10} padding={20} frame={{ maxWidth: "infinity", alignment: "leading" }}>
        <HStack>
          <Text font="caption" fontWeight="heavy" foregroundStyle="white/85" textCase="uppercase">Today's prompt</Text>
          <Spacer />
          <Button systemImage="dice" title="" tint="white" onPress={onSkip} />
        </HStack>
        <Text key={text} font={{ size: 26, weight: "bold", design: "serif" }} foregroundStyle="white"
          textEffect={{ type: "typewriter", duration: 1.2 }} lineLimit={2}>{text}</Text>
        <Spacer />
        <Button onPress={onDraw} pressedScale={0.95}>
          <HStack spacing={6} padding={{ horizontal: 16, vertical: 9 }} background="white" cornerRadius="capsule">
            <Image systemName="paintbrush.pointed.fill" foregroundStyle="orange" />
            <Text font="subheadline" fontWeight="bold" foregroundStyle="orange">Draw it</Text>
          </HStack>
        </Button>
      </VStack>
    </ZStack>
  );
}

function Pill({ icon, text, tint = "orange", onPress }: { icon: string; text: string; tint?: "orange" | "red"; onPress: () => void }) {
  return (
    <Button onPress={onPress} pressedScale={0.93}>
      <HStack spacing={6} padding={{ horizontal: 16, vertical: 11 }} background="ultraThinMaterial" cornerRadius="capsule" colorScheme="dark">
        <Image systemName={icon} foregroundStyle={tint === "red" ? "#fca5a5" : "#fdba74"} />
        <Text font="subheadline" fontWeight="semibold" foregroundStyle="white">{text}</Text>
      </HStack>
    </Button>
  );
}

export { PAPERS };
