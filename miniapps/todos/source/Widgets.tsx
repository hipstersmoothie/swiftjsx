// Home Screen widgets (declared in manifest.json). The host renders them ahead
// of time from the same store the app uses, so they show the real todos. The
// circle completes a todo right from the widget: a WidgetButton names an
// action below, which the host runs in the gadget, then draws the widget again.
import { VStack, HStack, Text, Image, Spacer, WidgetButton } from "swiftjsx";
import { startOfDay, startOfTomorrow } from "date-fns";
import { useTodos, inScope, sortTodos, updateTodo } from "./store";

type WidgetProps = { family: "small" | "medium" | "large"; date: Date };

function TodayWidget({ family, date }: WidgetProps) {
  const todos = useTodos((s) => s.todos);
  // The entry's day (the timeline has one for tomorrow, shown from midnight).
  const today = startOfDay(date).getTime();
  const due = sortTodos(todos.filter((t) => !t.done && inScope(t, { kind: "today" }, today)));
  const shown = due.slice(0, family === "large" ? 9 : family === "medium" ? 3 : 2);
  return (
    <VStack alignment="leading" spacing={6} frame={{ maxWidth: "infinity", maxHeight: "infinity", alignment: "topLeading" }}>
      <HStack>
        <Image systemName="calendar" foregroundStyle="blue" />
        <Text font="headline">Today</Text>
        <Spacer />
        <Text font="title2" bold foregroundStyle="blue">{due.length}</Text>
      </HStack>
      {shown.map((todo) => (
        <HStack key={todo.id} spacing={6}>
          <WidgetButton intent={{ action: "complete", args: { id: todo.id } }} buttonStyle="plain">
            <Image systemName="circle" foregroundStyle={todo.flagged ? "orange" : "secondary"} font="caption" />
          </WidgetButton>
          <Text font="subheadline" lineLimit={1}>{todo.title}</Text>
        </HStack>
      ))}
      {due.length === 0 ? <Text font="subheadline" foregroundStyle="secondary">Nothing due today</Text> : null}
      {due.length > shown.length ? <Text font="caption" foregroundStyle="secondary">{`${due.length - shown.length} more`}</Text> : null}
    </VStack>
  );
}

export const widgets = {
  today: {
    render: TodayWidget,
    // What's due changes at midnight: a second entry then.
    timeline: ({ now }: { now: Date }) => [{ date: now }, { date: startOfTomorrow() }],
    actions: {
      complete: ({ id }: { id: string }) => updateTodo(id, { done: true }),
    },
  },
};
