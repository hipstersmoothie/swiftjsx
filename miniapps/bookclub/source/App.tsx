// Book Club: an app for one atmosphere group (useGroup), made to be published
// there with its data shared, so every member sees and edits the same records.
// Whose turn it is to pick goes round the members in order; each member keeps
// their own progress and RSVP records (keyed by who they are), and a book's
// "pickedBy" and an item's `author` are member DIDs. Outside a group it still
// works, with just you in the club.
import { useState } from "react";
import {
  Navigator, Screen, List, Section, Text, HStack, VStack, Spacer, Button, Avatar, ProgressView, Slider,
  TextField, Sheet, DatePicker, Form, ToolbarItem, ContentUnavailable, Chip,
  useGroup, useCollection, haptic, celebrate, type GroupInfo, type GroupMember,
} from "swiftjsx";

type Member = { did: string; label: string; avatar: string | null; isMe: boolean; isAdmin: boolean };

/** The club's members (just you outside a group), in the group's order. */
function useMembers(group: GroupInfo | null): Member[] {
  if (!group || group.members.length === 0) return [{ did: "me", label: "You", avatar: null, isMe: true, isAdmin: true }];
  return group.members.map((m: GroupMember) => ({
    did: m.did, isMe: m.isMe, isAdmin: m.isAdmin, avatar: m.avatar,
    label: m.isMe ? "You" : m.name ?? (m.handle ? "@" + m.handle : "Someone"),
  }));
}

/** A record key for this member (records each member writes once, like their RSVP). */
function keyFor(did: string): string {
  return did.replace(/[^A-Za-z0-9]/g, "").slice(-40) || "me";
}

export default function App() {
  const group = useGroup();
  const members = useMembers(group);
  const me = group?.me ?? "me";
  const books = useCollection("book");
  const progress = useCollection("progress");
  const meeting = useCollection("meeting").get("next");
  const meetings = useCollection("meeting");
  const rsvps = useCollection("rsvp");
  const [adding, setAdding] = useState(false);
  const [planning, setPlanning] = useState(false);

  const nameOf = (did: string | null) => (did === null || did === me ? "You" : members.find((m) => m.did === did)?.label ?? "A past member");
  const sorted = [...books.items].sort((a, b) => a.value.startedAt.localeCompare(b.value.startedAt));
  const current = [...sorted].reverse().find((b) => !b.value.finishedAt);
  const finished = sorted.filter((b) => b.value.finishedAt).reverse();

  // Whose pick: the member after whoever picked last, in the group's order.
  const last = sorted[sorted.length - 1];
  const lastIndex = last ? members.findIndex((m) => m.did === last.value.pickedBy) : -1;
  const picker = members[(lastIndex + 1) % members.length];

  const myProgress = current ? progress.get(`${current.id}-${keyFor(me)}`)?.value.percent ?? 0 : 0;
  const progressOf = (did: string) => {
    if (!current) return 0;
    return progress.get(`${current.id}-${keyFor(did)}`)?.value.percent ?? 0;
  };

  const meetingAt = meeting?.value.at;
  const coming = (did: string) =>
    rsvps.get(`rsvp-${keyFor(did)}`)?.value.meetingAt === meetingAt ? rsvps.get(`rsvp-${keyFor(did)}`)?.value.going : undefined;
  const myRSVP = coming(me);
  const goingCount = members.filter((m) => coming(m.did) === true).length;

  return (
    <Navigator>
      <Screen title={group?.name ?? "Book Club"} titleDisplayMode={(group?.name.length ?? 0) > 16 ? "inline" : undefined}>
        <ToolbarItem placement="primaryAction">
          <Button systemImage="plus" title="Add a Book" onPress={() => setAdding(true)} />
        </ToolbarItem>
        <List>
          {!group ? (
            <Section>
              <ContentUnavailable
                systemImage="person.3"
                title="Better with your club"
                description="Publish this to your book club's group and everyone shares the same shelf, turns and meetings."
              />
            </Section>
          ) : group.description ? (
            <Section>
              <Text foregroundStyle="secondary">{group.description}</Text>
              {group.topics.length ? (
                <HStack spacing={6}>{group.topics.slice(0, 4).map((t) => <Chip key={t} label={t} />)}</HStack>
              ) : null}
            </Section>
          ) : null}

          <Section header="Up next to pick">
            <HStack spacing={12}>
              <Avatar src={picker.avatar} name={picker.isMe ? "" : picker.label} systemImage="person.fill" color={picker.isMe ? "orange" : undefined} size={44} />
              <VStack alignment="leading" spacing={2}>
                <Text font="headline">{picker.isMe ? "It's your pick!" : `${picker.label} picks next`}</Text>
                <Text font="caption" foregroundStyle="secondary">
                  {last ? `After ${nameOf(last.value.pickedBy)}'s pick, ${last.value.title}` : "The first pick of the club"}
                </Text>
              </VStack>
            </HStack>
          </Section>

          {current ? (
            <Section header="Reading now" footer={`Picked by ${nameOf(current.value.pickedBy)}`}>
              <VStack alignment="leading" spacing={4}>
                <Text font="title3" fontWeight="semibold">{current.value.title}</Text>
                <Text foregroundStyle="secondary">{current.value.author}</Text>
              </VStack>
              <VStack alignment="leading" spacing={6}>
                <Text font="subheadline">{`You're ${myProgress}% through`}</Text>
                <Slider
                  value={myProgress}
                  min={0}
                  max={100}
                  step={5}
                  onChange={(v) => {
                    const percent = Math.round(v);
                    progress.put(`${current.id}-${keyFor(me)}`, { bookId: current.id, percent });
                    if (percent === 100 && myProgress < 100) celebrate("confetti");
                  }}
                />
              </VStack>
              {members.filter((m) => !m.isMe).map((m) => (
                <HStack key={m.did} spacing={10}>
                  <Avatar src={m.avatar} name={m.label} size={28} />
                  <Text frame={{ width: 90, alignment: "leading" }} lineLimit={1}>{m.label}</Text>
                  <ProgressView value={progressOf(m.did) / 100} />
                  <Text font="caption" foregroundStyle="secondary" frame={{ width: 40, alignment: "trailing" }}>{`${progressOf(m.did)}%`}</Text>
                </HStack>
              ))}
              <Button
                title="We finished it"
                systemImage="checkmark.seal"
                onPress={() => {
                  books.update(current.id, { finishedAt: new Date().toISOString() });
                  haptic("success");
                }}
              />
            </Section>
          ) : (
            <Section header="Reading now">
              <Button title={picker.isMe ? "Pick the next book" : `Add ${picker.label}'s pick`} systemImage="book" onPress={() => setAdding(true)} />
            </Section>
          )}

          <Section header="Next meeting" footer={meetingAt ? `${goingCount} of ${members.length} coming` : undefined}>
            {meetingAt ? (
              <>
                <HStack>
                  <VStack alignment="leading" spacing={2}>
                    <Text date={new Date(meetingAt)} dateStyle="relative" font="headline" />
                    {meeting?.value.place ? <Text foregroundStyle="secondary">{meeting.value.place}</Text> : null}
                  </VStack>
                  <Spacer />
                  <Button title="Change" onPress={() => setPlanning(true)} />
                </HStack>
                <HStack spacing={8}>
                  <Chip label="I'm in" selected={myRSVP === true} onPress={() => { rsvps.put(`rsvp-${keyFor(me)}`, { meetingAt, going: true }); haptic("selection"); }} />
                  <Chip label="Can't make it" selected={myRSVP === false} onPress={() => { rsvps.put(`rsvp-${keyFor(me)}`, { meetingAt, going: false }); haptic("selection"); }} />
                </HStack>
                {members.filter((m) => !m.isMe).map((m) => {
                  const answer = coming(m.did);
                  return (
                    <HStack key={m.did} spacing={10}>
                      <Avatar src={m.avatar} name={m.label} size={28} />
                      <Text>{m.label}</Text>
                      <Spacer />
                      <Text foregroundStyle={answer === true ? "green" : "secondary"}>
                        {answer === true ? "Coming" : answer === false ? "Can't make it" : "No answer yet"}
                      </Text>
                    </HStack>
                  );
                })}
              </>
            ) : (
              <Button title="Plan the next meeting" systemImage="calendar.badge.plus" onPress={() => setPlanning(true)} />
            )}
          </Section>

          {finished.length ? (
            <Section header="The shelf">
              {finished.map((b) => (
                <HStack key={b.id}>
                  <VStack alignment="leading" spacing={2}>
                    <Text>{b.value.title}</Text>
                    <Text font="caption" foregroundStyle="secondary">{`${b.value.author} · ${nameOf(b.value.pickedBy)}'s pick`}</Text>
                  </VStack>
                  <Spacer />
                  <Text font="caption" foregroundStyle="orange">{"★".repeat(b.value.rating ?? 0)}</Text>
                </HStack>
              ))}
            </Section>
          ) : null}
        </List>

        <Sheet isPresented={adding} onDismiss={() => setAdding(false)} detents={["medium"]}>
          <AddBook
            pickerLabel={picker.isMe ? null : picker.label}
            onAdd={(title, author) => {
              books.add({ title, author, pickedBy: picker.did === "me" ? me : picker.did, startedAt: new Date().toISOString() });
              setAdding(false);
              haptic("success");
            }}
            onCancel={() => setAdding(false)}
          />
        </Sheet>
        <Sheet isPresented={planning} onDismiss={() => setPlanning(false)} detents={["medium"]}>
          <PlanMeeting
            initial={meeting?.value}
            onSave={(at, place) => {
              meetings.put("next", place ? { at, place } : { at });
              setPlanning(false);
            }}
            onCancel={() => setPlanning(false)}
          />
        </Sheet>
      </Screen>
    </Navigator>
  );
}

function AddBook({ pickerLabel, onAdd, onCancel }: { pickerLabel: string | null; onAdd: (title: string, author: string) => void; onCancel: () => void }) {
  const [title, setTitle] = useState("");
  const [author, setAuthor] = useState("");
  return (
    <Navigator>
      <Screen title={pickerLabel ? `${pickerLabel}'s pick` : "Your pick"} titleDisplayMode="inline">
        <ToolbarItem placement="cancellationAction"><Button title="Cancel" onPress={onCancel} /></ToolbarItem>
        <ToolbarItem placement="confirmationAction">
          <Button title="Add" onPress={() => title.trim() && onAdd(title.trim(), author.trim() || "Unknown")} />
        </ToolbarItem>
        <Form>
          <Section>
            <TextField value={title} onChange={setTitle} placeholder="Title" />
            <TextField value={author} onChange={setAuthor} placeholder="Author" />
          </Section>
        </Form>
      </Screen>
    </Navigator>
  );
}

function PlanMeeting({ initial, onSave, onCancel }: {
  initial?: { at: string; place?: string };
  onSave: (at: string, place: string) => void;
  onCancel: () => void;
}) {
  const [at, setAt] = useState(() => (initial ? new Date(initial.at) : nextTuesdayEvening()));
  const [place, setPlace] = useState(initial?.place ?? "");
  return (
    <Navigator>
      <Screen title="Next meeting" titleDisplayMode="inline">
        <ToolbarItem placement="cancellationAction"><Button title="Cancel" onPress={onCancel} /></ToolbarItem>
        <ToolbarItem placement="confirmationAction"><Button title="Save" onPress={() => onSave(at.toISOString(), place.trim())} /></ToolbarItem>
        <Form>
          <Section>
            <DatePicker value={at} onChange={setAt} />
            <TextField value={place} onChange={setPlace} placeholder="Where (Sam's place, the library…)" />
          </Section>
        </Form>
      </Screen>
    </Navigator>
  );
}

function nextTuesdayEvening(): Date {
  const d = new Date();
  d.setDate(d.getDate() + ((2 - d.getDay() + 7) % 7 || 7));
  d.setHours(19, 0, 0, 0);
  return d;
}
