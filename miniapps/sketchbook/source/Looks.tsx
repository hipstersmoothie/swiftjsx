// Looks: the sketch through photo filters. Small previews of every look render
// at once (maxSize 300); the chosen one renders full size to save or export.
import { useEffect, useState } from "react";
import {
  Navigator, Screen, ToolbarItem, VStack, HStack, ZStack, Text, Image, Button, ScrollView, ProgressView,
  filterImage, savePhoto, exportFile, share, haptic, toast, type ImageFilter,
} from "swiftjsx";
import type { Sketch } from "./store";

const LOOKS: { name: string; filters: ImageFilter[] }[] = [
  { name: "Original", filters: [] },
  { name: "Comic", filters: [{ type: "comic" }] },
  { name: "Noir", filters: [{ type: "noir" }, { type: "vignette", amount: 0.8 }] },
  { name: "Risograph", filters: [{ type: "posterize", amount: 0.7 }, { type: "grain", amount: 0.5 }] },
  { name: "Stained glass", filters: [{ type: "crystallize", amount: 0.35 }] },
  { name: "Neon", filters: [{ type: "invert" }, { type: "bloom", amount: 0.9 }] },
  { name: "Heat", filters: [{ type: "thermal" }] },
  { name: "Vintage", filters: [{ type: "sepia", amount: 0.8 }, { type: "vignette", amount: 0.6 }, { type: "grain", amount: 0.4 }] },
  { name: "Pixels", filters: [{ type: "pixelate", amount: 0.35 }] },
  { name: "Glow", filters: [{ type: "bloom", amount: 1 }, { type: "adjust", saturation: 1.6, warmth: 0.3 }] },
];

export function Looks({ sketch, onClose }: { sketch: Sketch; onClose: () => void }) {
  const [previews, setPreviews] = useState<(string | null)[]>(LOOKS.map(() => null));
  const [chosen, setChosen] = useState(0);
  const [full, setFull] = useState<string>(sketch.image);
  const [rendering, setRendering] = useState(false);

  useEffect(() => {
    let live = true;
    LOOKS.forEach((look, i) => {
      const run = look.filters.length ? filterImage(sketch.image, look.filters, { maxSize: 300 }) : Promise.resolve({ uri: sketch.image });
      run.then(
        (r) => live && setPreviews((all) => all.map((p, j) => (j === i ? r.uri : p))),
        () => {},
      );
    });
    return () => {
      live = false;
    };
  }, [sketch.image]);

  useEffect(() => {
    let live = true;
    const look = LOOKS[chosen];
    if (!look.filters.length) {
      setFull(sketch.image);
      return;
    }
    setRendering(true);
    filterImage(sketch.image, look.filters, { maxSize: 1600 }).then(
      (r) => {
        if (!live) return;
        setFull(r.uri);
        setRendering(false);
      },
      (e) => {
        if (!live) return;
        setRendering(false);
        toast(String(e?.message ?? e));
      },
    );
    return () => {
      live = false;
    };
  }, [chosen, sketch.image]);

  const name = `${sketch.title}${chosen ? ` (${LOOKS[chosen].name})` : ""}`.replace(/[/\\:]/g, "-");

  return (
    <Navigator>
      <Screen title="Looks" titleDisplayMode="inline">
        <VStack spacing={16} padding={16}>
          <ZStack frame={{ maxWidth: "infinity", maxHeight: "infinity" }}>
            <Image src={full} contentMode="fit" cornerRadius={16} shadow={{ radius: 14, y: 6, color: "black/20" }}
              effect={{ type: "ripple", trigger: chosen }} />
            {rendering ? <ProgressView /> : null}
          </ZStack>
          <ScrollView axis="horizontal" showsIndicators={false}>
            <HStack spacing={10} padding={{ vertical: 4 }}>
              {LOOKS.map((look, i) => (
                <Button key={look.name} onPress={() => { setChosen(i); haptic("selection"); }} pressedScale={0.93}>
                  <VStack spacing={6}>
                    <ZStack frame={{ width: 76, height: 96 }} background="tertiarySystemFill" cornerRadius={12}
                      border={{ color: chosen === i ? "orange" : "clear", width: 3 }}>
                      {previews[i] ? <Image src={previews[i]!} contentMode="fill" frame={{ width: 76, height: 96 }} /> : <ProgressView />}
                    </ZStack>
                    <Text font="caption2" fontWeight={chosen === i ? "bold" : "regular"} foregroundStyle={chosen === i ? "orange" : "secondary"}>{look.name}</Text>
                  </VStack>
                </Button>
              ))}
            </HStack>
          </ScrollView>
          <HStack spacing={10}>
            <Button onPress={async () => {
              if (await savePhoto(full)) { toast("Saved to Photos", { systemImage: "checkmark" }); haptic("success"); }
            }} pressedScale={0.95}>
              <Action icon="square.and.arrow.down" text="Photos" />
            </Button>
            <Button onPress={async () => {
              const result = await exportFile({ name: `${name}.jpg`, uri: full });
              if (result === "saved") toast("Saved to Files", { systemImage: "folder" });
            }} pressedScale={0.95}>
              <Action icon="folder" text="Files" />
            </Button>
            <Button onPress={() => void share({ url: full })} pressedScale={0.95}>
              <Action icon="square.and.arrow.up" text="Share" />
            </Button>
          </HStack>
        </VStack>
        <ToolbarItem placement="confirmationAction">
          <Button title="Done" onPress={onClose} />
        </ToolbarItem>
      </Screen>
    </Navigator>
  );
}

function Action({ icon, text }: { icon: string; text: string }) {
  return (
    <VStack spacing={6} frame={{ maxWidth: "infinity", height: 64 }} background="orange/12" cornerRadius={16}>
      <Image systemName={icon} font="title3" foregroundStyle="orange" />
      <Text font="caption" fontWeight="semibold" foregroundStyle="orange">{text}</Text>
    </VStack>
  );
}
