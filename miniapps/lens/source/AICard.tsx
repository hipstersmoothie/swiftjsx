// What Apple's on-device model makes of the photo (from Vision's findings,
// since the model reads text, not pixels), and questions about it. Without
// Apple Intelligence the card says why, kindly, and the rest of the app works.
import { useEffect, useState, type ReactNode } from "react";
import { VStack, HStack, ZStack, Text, Image, TextField, Button, Circle, ProgressView, ai, haptic, type AIAvailability } from "swiftjsx";

export type Findings = { labels: string[]; lines: string[]; faces: number };
type Description = { emoji: string; title: string; caption: string; ideas: string[] };

export function AICard({ availability, findings, photoId }: { availability: AIAvailability | null; findings: Findings | null; photoId: string }) {
  if (availability === null) {
    return (
      <Card>
        <ProgressView label="Checking for Apple Intelligence…" />
      </Card>
    );
  }
  if (availability !== "available") return <Unavailable availability={availability} />;
  if (!findings) {
    return (
      <Card>
        <Header />
        <Text font="title3" fontWeight="semibold" redacted>Looking at the photo carefully</Text>
        <Text redacted>A sentence or two about what's in the picture goes here.</Text>
      </Card>
    );
  }
  return <Describe key={photoId} findings={findings} />;
}

function context(findings: Findings) {
  const parts = [`Vision's labels for the photo, most likely first: ${findings.labels.join(", ") || "none"}.`];
  if (findings.lines.length) parts.push(`Text in the photo, line by line: ${findings.lines.slice(0, 25).join(" / ")}.`);
  if (findings.faces) parts.push(`It has ${findings.faces} face${findings.faces > 1 ? "s" : ""}.`);
  return parts.join(" ");
}

function Describe({ findings }: { findings: Findings }) {
  const [description, setDescription] = useState<Description | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [question, setQuestion] = useState("");
  const [answer, setAnswer] = useState("");
  const [asking, setAsking] = useState(false);

  useEffect(() => {
    let live = true;
    ai.generateObject<Description>(
      `${context(findings)}\nDescribe the photo for someone who can't see it.`,
      {
        type: "object",
        properties: {
          emoji: { type: "string", description: "One emoji that sums up the photo" },
          title: { type: "string", description: "A short, warm title, three to six words" },
          caption: { type: "string", description: "One or two sentences describing the photo. Read any text in it carefully; don't invent details." },
          ideas: {
            type: "array", minItems: 3, maxItems: 3, items: { type: "string" },
            description: "Three short, playful things to do with this photo: a recipe if it's food, a caption for a pet, the gist of a menu or sign, a trip idea for a place",
          },
        },
        required: ["emoji", "title", "caption", "ideas"],
      },
      { instructions: "You are a friendly, observant guide. Be concise and concrete.", temperature: 0.7 },
    ).then(
      (d) => {
        if (!live) return;
        setDescription(d);
        haptic("success");
      },
      (e) => live && setError(String(e?.message ?? e)),
    );
    return () => {
      live = false;
    };
  }, [findings]);

  const ask = async () => {
    if (!question.trim() || asking) return;
    setAsking(true);
    setAnswer("");
    try {
      await ai.generate(`${context(findings)}\nQuestion about the photo: ${question.trim()}`, {
        instructions: "Answer in at most three sentences, from what's known about the photo. If you can't tell, say so playfully.",
        onText: setAnswer,
      });
    } catch (e: any) {
      setAnswer(String(e?.message ?? e));
    }
    setAsking(false);
  };

  return (
    <Card>
      <Header />
      {error ? (
        <VStack alignment="leading" spacing={4}>
          <Text font="headline">The model didn't answer this time</Text>
          <Text font="subheadline" foregroundStyle="secondary">
            {error.includes("GenerationError") ? "Apple Intelligence said it was ready but couldn't run here (the simulator does this). On an iPhone with Apple Intelligence, a description appears here." : error}
          </Text>
        </VStack>
      ) : !description ? (
        <VStack alignment="leading" spacing={8}>
          <Text font="title3" fontWeight="semibold" textEffect={{ type: "shimmer" }}>Thinking about it…</Text>
          <Text redacted>A sentence or two about what's in the picture goes here, written on the phone.</Text>
        </VStack>
      ) : (
        <VStack alignment="leading" spacing={10}>
          <HStack spacing={10}>
            <Text font={{ size: 40 }}>{description.emoji}</Text>
            <Text font="title2" fontWeight="bold" textEffect={{ type: "fadeIn", duration: 0.8 }}>{description.title}</Text>
          </HStack>
          <Text textEffect={{ type: "typewriter", duration: 1.6 }}>{description.caption}</Text>
          <VStack alignment="leading" spacing={6}>
            {description.ideas.map((idea, i) => (
              <HStack key={i} spacing={8} alignment="top">
                <Image systemName="lightbulb.fill" foregroundStyle="yellow" font="footnote" />
                <Text font="subheadline" foregroundStyle="secondary">{idea}</Text>
              </HStack>
            ))}
          </VStack>
        </VStack>
      )}
      {error ? null : (
      <HStack spacing={8}>
        <TextField value={question} onChange={setQuestion} placeholder="Ask about this photo" onSubmit={ask} submitLabel="send"
          padding={{ horizontal: 12, vertical: 10 }} background="tertiarySystemFill" cornerRadius={12} />
        <Button systemImage={asking ? "ellipsis" : "arrow.up"} title="" buttonStyle="borderedProminent" disabled={!question.trim() || asking}
          onPress={ask} cornerRadius="capsule" />
      </HStack>
      )}
      {answer ? <Text font="callout" padding={12} frame={{ maxWidth: "infinity", alignment: "leading" }} background="indigo/10" cornerRadius={12}>{answer}</Text> : null}
    </Card>
  );
}

function Header() {
  return (
    <HStack spacing={6}>
      <Image systemName="sparkles" foregroundStyle={{ gradient: ["#f472b6", "#818cf8", "#22d3ee"] }} font="headline" />
      <Text font="caption" fontWeight="bold" foregroundStyle="secondary" textCase="uppercase">On-device description</Text>
    </HStack>
  );
}

function Unavailable({ availability }: { availability: AIAvailability }) {
  const [title, message] =
    availability === "turnedOff" ? ["Turn on Apple Intelligence", "Descriptions and questions use Apple's on-device model. Switch on Apple Intelligence in Settings and they'll appear here."]
      : availability === "downloading" ? ["The model is still downloading", "Apple Intelligence is getting ready on this phone. Come back in a little while."]
        : ["Descriptions need Apple Intelligence", "This device can't run Apple's on-device model, so there's no written description. Everything below comes from Vision, which works everywhere."];
  return (
    <Card>
      <HStack spacing={14} alignment="top">
        <ZStack frame={{ width: 48, height: 48 }}>
          <Circle fill={{ gradient: ["#f472b6", "#818cf8", "#22d3ee"], start: "topLeading", end: "bottomTrailing" }} />
          <Image systemName={availability === "downloading" ? "arrow.down.circle" : "sparkles"} font="title2" foregroundStyle="white"
            symbolEffect={{ type: "pulse", active: availability === "downloading" }} />
        </ZStack>
        <VStack alignment="leading" spacing={4}>
          <Text font="headline">{title}</Text>
          <Text font="subheadline" foregroundStyle="secondary">{message}</Text>
        </VStack>
      </HStack>
    </Card>
  );
}

export function Card({ children }: { children: ReactNode }) {
  return (
    <VStack alignment="leading" spacing={12} padding={16} frame={{ maxWidth: "infinity", alignment: "leading" }}
      background="secondarySystemGroupedBackground" cornerRadius={20}>
      {children}
    </VStack>
  );
}
