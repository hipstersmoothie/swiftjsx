// Lens: pick a photo (or take one, or try a sample) and the phone tells you
// what's in it. Vision labels it, reads its text (with boxes over the photo)
// and counts faces; Apple's on-device model writes a description and answers
// questions; the subject lifts out as a sticker. Nothing leaves the phone.
import { useEffect, useState } from "react";
import {
  Navigator, Screen, ToolbarItem, ScrollView, VStack, HStack, ZStack, Text, Image, Button, Spacer, ShareLink,
  RoundedRectangle, MeshGradient, ParticleView, ProgressView, Toggle,
  pickPhoto, takePhoto, savePhoto, classifyImage, recognizeText, detectFaces, removeBackground, useAIAvailability,
  usePersistentState, withAnimation, haptic, toast, celebrate, type ImageRegion,
} from "swiftjsx";
import { SAMPLES, emojiFor, prettyLabel, type Picture } from "./samples";
import { AICard, Card, type Findings } from "./AICard";

type Line = { text: string; box: ImageRegion };
type Sticker = { uri: string; width: number; height: number };

function settle<T>(promise: Promise<T>): Promise<{ value: T | null; error: string | null }> {
  return promise.then(
    (value) => ({ value, error: null }),
    (e) => ({ value: null, error: String(e?.message ?? e) }),
  );
}

export default function App() {
  const availability = useAIAvailability();
  // The last sample stays open next time (photos from the library aren't kept: they're big).
  const [lastSample, setLastSample] = usePersistentState<string | null>("lastSample", null);
  const [photo, setPhoto] = useState<Picture | null>(() => SAMPLES.find((s) => s.id === lastSample) ?? null);
  const [labels, setLabels] = useState<{ label: string; confidence: number }[] | null>(null);
  const [lines, setLines] = useState<Line[]>([]);
  const [faces, setFaces] = useState<ImageRegion[]>([]);
  const [findings, setFindings] = useState<Findings | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [labelsError, setLabelsError] = useState<string | null>(null);
  const [showBoxes, setShowBoxes] = useState(true);
  const [width, setWidth] = useState(0);
  const [sticker, setSticker] = useState<Sticker | null>(null);
  const [lifting, setLifting] = useState(false);
  const [stickerError, setStickerError] = useState<string | null>(null);

  useEffect(() => {
    if (!photo) return;
    let live = true;
    setLabels(null);
    setLines([]);
    setFaces([]);
    setFindings(null);
    setError(null);
    setLabelsError(null);
    setSticker(null);
    setStickerError(null);
    // Each Vision request on its own: one failing (the simulator can't run the
    // classifier) leaves the others.
    Promise.all([
      settle(classifyImage(photo.uri, { limit: 8 })),
      settle(recognizeText(photo.uri)),
      settle(detectFaces(photo.uri)),
    ]).then(([found, text, people]) => {
      if (!live) return;
      if (found.error && text.error && people.error) {
        setError(found.error);
        setFindings({ labels: [], lines: [], faces: 0 });
        return;
      }
      const top = (found.value ?? []).filter((l) => l.confidence > 0.15).slice(0, 6);
      const read = (text.value ?? []).filter((t) => t.confidence > 0.3);
      withAnimation("smooth", () => {
        setLabels(top);
        setLabelsError(found.error);
        setLines(read);
        setFaces((people.value ?? []).map((f) => f.box));
      });
      setFindings({ labels: top.map((l) => l.label), lines: read.map((t) => t.text), faces: people.value?.length ?? 0 });
      haptic("light");
    });
    return () => {
      live = false;
    };
  }, [photo]);

  const open = (picture: Picture | null, sample?: string) => {
    withAnimation("spring", () => setPhoto(picture));
    setLastSample(sample ?? null);
  };

  const choose = async () => {
    const picked = await pickPhoto({ maxSize: 1600 });
    if (picked) open({ id: `photo-${Date.now()}`, ...picked });
  };

  const shoot = async () => {
    try {
      const shot = await takePhoto({ maxSize: 1600 });
      if (shot) open({ id: `photo-${Date.now()}`, ...shot });
    } catch (e: any) {
      toast(String(e?.message ?? e), { systemImage: "camera" });
    }
  };

  const lift = async () => {
    if (!photo) return;
    setLifting(true);
    setStickerError(null);
    try {
      const cut = await removeBackground(photo.uri, { crop: true });
      withAnimation("bouncy", () => setSticker(cut));
      celebrate("confetti", { emoji: "✨" });
      haptic("success");
    } catch (e: any) {
      setStickerError(String(e?.message ?? e));
    }
    setLifting(false);
  };

  return (
    <Navigator>
      <Screen title="Lens" titleDisplayMode={photo ? "inline" : "large"} background="systemGroupedBackground">
        <ScrollView>
          <VStack spacing={16} padding={16} onLayout={(s) => setWidth(s.width - 32)}>
            {!photo ? (
              <Start onChoose={choose} onShoot={shoot} onSample={(s) => open(s, s.id)} />
            ) : (
              <>
                <PhotoView photo={photo} width={width} lines={showBoxes ? lines : []} faces={showBoxes ? faces : []} scanning={!findings} />
                {error ? (
                  <Card>
                    <Label icon="exclamationmark.triangle" text="Couldn't look at this photo" />
                    <Text foregroundStyle="secondary">{error}</Text>
                  </Card>
                ) : null}
                <AICard availability={availability} findings={findings} photoId={photo.id} />
                <Card>
                  <Label icon="eye" text="What Vision sees" />
                  {labelsError ? (
                    <HStack spacing={8} alignment="top">
                      <Image systemName="iphone" foregroundStyle="secondary" />
                      <Text font="subheadline" foregroundStyle="secondary">
                        {labelsError.includes("espresso") ? "Vision's classifier can't run in the simulator. On an iPhone, this lists what's in the photo." : labelsError}
                      </Text>
                    </HStack>
                  ) : !labels ? (
                    <ProgressView label="Looking…" />
                  ) : labels.length === 0 ? (
                    <Text foregroundStyle="secondary">Nothing it's sure about.</Text>
                  ) : (
                    <VStack spacing={10}>
                      {labels.map((l, i) => (
                        <HStack key={l.label} spacing={10} initial={{ opacity: 0, x: -12 }} initialAnimation={{ type: "spring", delay: i * 0.05 }}>
                          <Text font="title3">{emojiFor(l.label)}</Text>
                          <Text font="body" fontWeight="medium">{prettyLabel(l.label)}</Text>
                          <Spacer />
                          <ZStack alignment="leading" frame={{ width: 90, height: 8 }}>
                            <RoundedRectangle cornerRadius={4} fill="tertiarySystemFill" />
                            <RoundedRectangle cornerRadius={4} fill={{ gradient: ["#2dd4bf", "#6366f1"] }} frame={{ width: 90 * l.confidence }} />
                          </ZStack>
                          <Text font="caption" foregroundStyle="secondary" monospacedDigit frame={{ width: 36, alignment: "trailing" }}>
                            {`${Math.round(l.confidence * 100)}%`}
                          </Text>
                        </HStack>
                      ))}
                      {faces.length ? <Text font="footnote" foregroundStyle="secondary">{`${faces.length === 1 ? "One face" : `${faces.length} faces`} (no one is identified)`}</Text> : null}
                    </VStack>
                  )}
                </Card>
                {lines.length ? (
                  <Card>
                    <HStack>
                      <Label icon="text.viewfinder" text={`Text · ${lines.length} line${lines.length > 1 ? "s" : ""}`} />
                      <Spacer />
                      <ShareLink text={lines.map((l) => l.text).join("\n")}>
                        <Image systemName="square.and.arrow.up" />
                      </ShareLink>
                    </HStack>
                    <Text font={{ size: 17, design: "serif" }} selectable lineSpacing={4}>{lines.map((l) => l.text).join("\n")}</Text>
                    <Toggle label="Boxes on the photo" value={showBoxes} onChange={setShowBoxes} />
                  </Card>
                ) : null}
                <StickerCard sticker={sticker} lifting={lifting} error={stickerError} onLift={lift} />
              </>
            )}
          </VStack>
        </ScrollView>
        {photo ? (
          <ToolbarItem placement="primaryAction">
            <Button title="New" systemImage="plus.viewfinder" onPress={() => open(null)} />
          </ToolbarItem>
        ) : null}
      </Screen>
    </Navigator>
  );
}

function Label({ icon, text }: { icon: string; text: string }) {
  return (
    <HStack spacing={6}>
      <Image systemName={icon} foregroundStyle="teal" font="headline" />
      <Text font="caption" fontWeight="bold" foregroundStyle="secondary" textCase="uppercase">{text}</Text>
    </HStack>
  );
}

function Start({ onChoose, onShoot, onSample }: { onChoose: () => void; onShoot: () => void; onSample: (s: Picture) => void }) {
  return (
    <VStack spacing={20}>
      <ZStack frame={{ maxWidth: "infinity", height: 300 }} cornerRadius={28}>
        <MeshGradient columns={3} rows={3} animated colors={["#0f766e", "#14b8a6", "#0e7490", "#4338ca", "#2dd4bf", "#6366f1", "#134e4a", "#1e3a8a", "#312e81"]} />
        <ParticleView preset="sparkles" birthRate={0.6} colors={["#ffffff", "#a5f3fc"]} />
        <VStack spacing={14} padding={24}>
          <Image systemName="camera.viewfinder" font={{ size: 64, weight: "light" }} foregroundStyle="white" symbolEffect={{ type: "breathe", active: true }} />
          <Text font={{ size: 28, weight: "bold", design: "rounded" }} foregroundStyle="white" textAlignment="center"
            textEffect={{ type: "fadeIn", duration: 1 }}>What's in this photo?</Text>
          <Text font="subheadline" foregroundStyle="white/85" textAlignment="center">
            Labels, text and a description, worked out on this phone. Nothing is uploaded.
          </Text>
        </VStack>
      </ZStack>
      <HStack spacing={12}>
        <Button onPress={onChoose} pressedScale={0.95}>
          <BigButton icon="photo.on.rectangle" text="Choose photo" color="teal" />
        </Button>
        <Button onPress={onShoot} pressedScale={0.95}>
          <BigButton icon="camera.fill" text="Take photo" color="indigo" />
        </Button>
      </HStack>
      <VStack alignment="leading" spacing={10}>
        <Text font="headline">Or try one of these</Text>
        <ScrollView axis="horizontal" showsIndicators={false}>
          <HStack spacing={12}>
            {SAMPLES.map((sample) => (
              <Button key={sample.id} onPress={() => onSample(sample)} pressedScale={0.94}>
                <VStack spacing={6}>
                  <Image src={sample.uri} contentMode="fill" matchedId={sample.id} frame={{ width: 120, height: 150 }} cornerRadius={18} />
                  <Text font="caption" fontWeight="medium" foregroundStyle="secondary">{sample.name ?? ""}</Text>
                </VStack>
              </Button>
            ))}
          </HStack>
        </ScrollView>
      </VStack>
    </VStack>
  );
}

function BigButton({ icon, text, color }: { icon: string; text: string; color: "teal" | "indigo" }) {
  return (
    <VStack spacing={8} frame={{ maxWidth: "infinity", height: 84 }} background={`${color}/15`} cornerRadius={20}>
      <Image systemName={icon} font="title2" foregroundStyle={color} />
      <Text font="subheadline" fontWeight="semibold" foregroundStyle={color}>{text}</Text>
    </VStack>
  );
}

function PhotoView({ photo, width, lines, faces, scanning }: { photo: Picture; width: number; lines: Line[]; faces: ImageRegion[]; scanning: boolean }) {
  const w = Math.max(width, 1);
  const h = Math.min(w * (photo.height / photo.width), 520);
  // With a height cap the image is cropped to fill: boxes follow the visible part.
  const scale = Math.max(w / photo.width, h / photo.height);
  const shownW = photo.width * scale, shownH = photo.height * scale;
  const dx = (shownW - w) / 2, dy = (shownH - h) / 2;
  const place = (b: ImageRegion) => ({ x: b.x * shownW - dx, y: b.y * shownH - dy, width: b.width * shownW, height: b.height * shownH });
  return (
    <ZStack alignment="topLeading" frame={{ width: w, height: h }} cornerRadius={24} shadow={{ radius: 16, y: 6, color: "black/25" }}>
      <Image src={photo.uri} contentMode="fill" matchedId={photo.id} frame={{ width: w, height: h }} />
      {lines.map((line, i) => {
        const r = place(line.box);
        return (
          <RoundedRectangle key={`t${i}`} cornerRadius={4} fill="#fde047/25" stroke="#fde047" lineWidth={1.5}
            frame={{ width: r.width + 6, height: r.height + 4 }} offset={{ x: r.x - 3, y: r.y - 2 }}
            initial={{ opacity: 0, scale: 1.2 }} initialAnimation={{ type: "spring", delay: i * 0.03 }} />
        );
      })}
      {faces.map((face, i) => {
        const r = place(face);
        return (
          <RoundedRectangle key={`f${i}`} cornerRadius={12} stroke="#5eead4" lineWidth={2.5} dash={[6, 4]}
            frame={{ width: r.width, height: r.height }} offset={{ x: r.x, y: r.y }} />
        );
      })}
      {scanning ? (
        <ZStack frame={{ width: w, height: h }} background="black/25">
          <ParticleView preset="sparkles" birthRate={3} colors={["#5eead4", "#ffffff"]} />
          <Text font="headline" foregroundStyle="white" textEffect={{ type: "shimmer" }}>Looking…</Text>
        </ZStack>
      ) : null}
    </ZStack>
  );
}

function StickerCard({ sticker, lifting, error, onLift }: { sticker: Sticker | null; lifting: boolean; error: string | null; onLift: () => void }) {
  return (
    <Card>
      <Label icon="scissors" text="Sticker" />
      {sticker ? (
        <VStack spacing={12} frame={{ maxWidth: "infinity" }}>
          <ZStack frame={{ maxWidth: "infinity", height: 240 }} background={{ gradient: ["#ccfbf1", "#e0e7ff"] }} cornerRadius={18}>
            <ParticleView preset="sparkles" birthRate={1.5} colors={["#f472b6", "#fde047"]} />
            <Image src={sticker.uri} contentMode="fit" frame={{ width: 200, height: 200 }} shadow={{ radius: 10, y: 6, color: "black/30" }}
              rotation={-4} initial={{ scale: 0.4, opacity: 0 }} initialAnimation="bouncy" />
          </ZStack>
          <HStack spacing={12}>
            <Button title="Save to Photos" systemImage="square.and.arrow.down" buttonStyle="borderedProminent" tint="teal"
              onPress={async () => {
                if (await savePhoto(sticker.uri)) toast("Saved", { systemImage: "checkmark" });
              }} />
            <ShareLink url={sticker.uri}><Text>Share</Text></ShareLink>
          </HStack>
        </VStack>
      ) : (
        <VStack alignment="leading" spacing={8}>
          <Text foregroundStyle="secondary">Lift the main subject out of its background.</Text>
          <Button title={lifting ? "Lifting…" : "Make a sticker"} systemImage="wand.and.stars" buttonStyle="bordered" tint="teal"
            disabled={lifting} onPress={onLift} />
          {error ? (
            <HStack spacing={8} alignment="top">
              <Image systemName="iphone" foregroundStyle="secondary" />
              <Text font="footnote" foregroundStyle="secondary">
                {error.includes("simulator") || error.includes("phone") ? "Stickers need a real iPhone: the simulator can't lift subjects." : error}
              </Text>
            </HStack>
          ) : null}
        </VStack>
      )}
    </Card>
  );
}
