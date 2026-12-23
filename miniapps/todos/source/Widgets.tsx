// The Home Screen widget (declared in manifest.json). The host renders it ahead
// of time from the same store the app uses, so it shows the real todos: a ring
// for the day, what's next, and on the large one the week ahead. The circles
// complete a todo right from the widget: a WidgetButton names an action below,
// which the host runs in the gadget, then draws the widget again.
import {
  VStack, HStack, ZStack, Text, Image, Spacer, Circle, RoundedRectangle, WidgetButton, defineWidgets, type WidgetProps,
} from "swiftjsx";
import { addDays, format, startOfDay, startOfTomorrow } from "date-fns";
import { useTodos, useLists, inScope, sortTodos, updateTodo, type Todo, type TodoList } from "./store";

const fill = { maxWidth: "infinity", maxHeight: "infinity", alignment: "topLeading" } as const;
const DONE = "#ffd84d";

/** The day so far: what's left, inside how much of it is done. */
function DayRing({ left, total, size }: { left: number; total: number; size: number }) {
  const width = size * 0.12;
  const frame = { width: size - width, height: size - width };
  const progress = total ? (total - left) / total : 1;
  return (
    <ZStack frame={{ width: size, height: size }}>
      <Circle stroke="white/20" lineWidth={width} frame={frame} />
      {progress > 0 ? <Circle stroke={DONE} lineWidth={width} trim={[0, progress]} rotation={-90} frame={frame} /> : null}
      {left > 0 ? (
        <Text font={{ size: size * 0.46, weight: "black", design: "rounded" }}>{left}</Text>
      ) : (
        <Image systemName="checkmark" font={{ size: size * 0.36, weight: "black" }} foregroundStyle={DONE} />
      )}
    </ZStack>
  );
}

function Check({ todo, size = 22 }: { todo: Todo; size?: number }) {
  return (
    <WidgetButton intent={{ action: "complete", args: { id: todo.id } }} buttonStyle="plain" accessibilityLabel={`Complete ${todo.title}`}>
      <ZStack frame={{ width: size, height: size }}>
        <Circle fill="white/15" />
        <Circle stroke={todo.flagged ? DONE : "white"} lineWidth={2} frame={{ width: size - 2, height: size - 2 }} />
      </ZStack>
    </WidgetButton>
  );
}

function Row({ todo, list, today }: { todo: Todo; list?: TodoList; today: number }) {
  const late = todo.due !== null && todo.due < today;
  return (
    <HStack spacing={9} padding={{ horizontal: 9 }} frame={{ maxWidth: "infinity", height: 37, alignment: "leading" }} background="white/12" cornerRadius={12}>
      <Check todo={todo} />
      <Text font={{ size: 14, weight: "semibold", design: "rounded" }} lineLimit={1}>{todo.title}</Text>
      <Spacer minLength={0} />
      {late ? <Text font={{ size: 11, weight: "bold", design: "rounded" }} foregroundStyle={DONE}>Late</Text>
        : list ? <Image systemName={list.icon} font={{ size: 11, weight: "semibold" }} opacity={0.6} /> : null}
    </HStack>
  );
}

/** The next seven days, a block for each todo due. */
function WeekAhead({ todos, today }: { todos: Todo[]; today: number }) {
  const days = Array.from({ length: 7 }, (_, i) => addDays(today, i));
  return (
    <HStack alignment="bottom" spacing={6} frame={{ maxWidth: "infinity" }}>
      {days.map((day, i) => {
        const due = Math.min(4, todos.filter((t) => !t.done && t.due !== null && (i === 0 ? t.due <= today : t.due === day.getTime())).length);
        return (
          <VStack key={i} spacing={3} frame={{ maxWidth: "infinity" }}>
            {Array.from({ length: Math.max(due, 1) }, (_, n) => (
              <RoundedRectangle key={n} cornerRadius={3.5} fill={due === 0 ? "white/14" : i === 0 ? DONE : "white/85"} frame={{ maxWidth: "infinity", height: 9 }} />
            ))}
            <Text font={{ size: 11, weight: "bold", design: "rounded" }} opacity={i === 0 ? 1 : 0.65} padding={{ top: 2 }}>{format(day, "EEEEE")}</Text>
          </VStack>
        );
      })}
    </HStack>
  );
}

function TodayWidget({ family, date }: WidgetProps) {
  const todos = useTodos();
  const lists = useLists();
  // The entry's day (the timeline has one for tomorrow, shown from midnight).
  const today = startOfDay(date).getTime();
  // With what was finished today, so a late one that's done still fills the ring.
  const all = todos.filter((t) => inScope(t, { kind: "today" }, today) || (t.doneAt !== null && startOfDay(t.doneAt).getTime() === today));
  // Late ones first, then flagged.
  const due = sortTodos(all.filter((t) => !t.done)).sort((a, b) => a.due! - b.due! || Number(b.flagged) - Number(a.flagged));
  const more = (shown: number) => (due.length > shown ? `${due.length - shown} more` : null);

  if (family === "small") {
    const next = due[0];
    return (
      <VStack alignment="leading" spacing={0} colorScheme="dark" foregroundStyle="white" frame={fill}>
        <HStack alignment="top" spacing={8}>
          <DayRing left={due.length} total={all.length} size={62} />
          <Spacer minLength={0} />
          <VStack alignment="trailing" spacing={0}>
            <Text font={{ size: 15, weight: "heavy", design: "rounded" }} lineLimit={1} fixedSize>Today</Text>
            {more(1) ? <Text font={{ size: 12, weight: "semibold", design: "rounded" }} opacity={0.7}>{more(1)}</Text> : null}
          </VStack>
        </HStack>
        <Spacer minLength={6} />
        {next ? (
          <HStack alignment="center" spacing={9}>
            <Check todo={next} size={26} />
            <Text font={{ size: 14, weight: "semibold", design: "rounded" }} lineLimit={2} minimumScaleFactor={0.9}>{next.title}</Text>
          </HStack>
        ) : (
          <Text font={{ size: 15, weight: "heavy", design: "rounded" }}>All done</Text>
        )}
      </VStack>
    );
  }

  const rows = due.slice(0, family === "large" ? 4 : 3);
  const list = (
    <VStack alignment="leading" spacing={6} frame={{ maxWidth: "infinity" }}>
      {rows.map((todo) => <Row key={todo.id} todo={todo} list={lists.find((l) => l.id === todo.listId)} today={today} />)}
      {due.length === 0 ? <Text font={{ size: 17, weight: "heavy", design: "rounded" }}>Nothing left today</Text> : null}
    </VStack>
  );

  if (family === "medium") {
    return (
      <HStack spacing={16} colorScheme="dark" foregroundStyle="white" frame={{ maxWidth: "infinity", maxHeight: "infinity" }}>
        <VStack spacing={5}>
          <DayRing left={due.length} total={all.length} size={86} />
          <Text font={{ size: 14, weight: "heavy", design: "rounded" }}>Today</Text>
          {more(rows.length) ? <Text font={{ size: 11, weight: "semibold", design: "rounded" }} opacity={0.7}>{more(rows.length)}</Text> : null}
        </VStack>
        {list}
      </HStack>
    );
  }

  return (
    <VStack alignment="leading" spacing={14} colorScheme="dark" foregroundStyle="white" frame={fill}>
      <HStack spacing={14}>
        <DayRing left={due.length} total={all.length} size={76} />
        <VStack alignment="leading" spacing={1}>
          <Text font={{ size: 26, weight: "black", design: "rounded" }}>Today</Text>
          <Text font={{ size: 14, weight: "semibold", design: "rounded" }} opacity={0.75}>{format(date, "EEEE, MMMM d")}</Text>
          {more(rows.length) ? <Text font={{ size: 13, weight: "semibold", design: "rounded" }} opacity={0.75}>{more(rows.length)}</Text> : null}
        </VStack>
      </HStack>
      {list}
      <Spacer minLength={0} />
      <WeekAhead todos={todos} today={today} />
    </VStack>
  );
}

export const widgets = defineWidgets({
  today: {
    render: TodayWidget,
    background: { gradient: ["#1f49b6", "#2b62dc"] },
    // What's due changes at midnight: a second entry then.
    timeline: ({ now }) => [{ date: now }, { date: startOfTomorrow() }],
    actions: {
      complete: ({ id }: { id: string }) => updateTodo(id, { done: true }),
    },
  },
});
