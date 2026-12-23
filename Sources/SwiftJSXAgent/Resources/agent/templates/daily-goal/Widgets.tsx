import { startOfTomorrow } from "date-fns";
import { Backdrop, BigNumber, HStack, RoundButton, RoundedRectangle, Spacer, Text, VStack, ZStack, defineWidgets, themes, type WidgetProps } from "swiftjsx";
import { GOAL, addGlasses, inARow, look, useDays } from "./days";

const { highlight, text } = themes[look.theme];
const fill = { maxWidth: "infinity", maxHeight: "infinity", alignment: "topLeading" } as const;
// Keeps small text readable wherever the waterline is.
const lift = { radius: 3, color: "#000000/45" } as const;

function Today({ date }: WidgetProps) {
  const { glasses } = useDays(date);
  return (
    <VStack alignment="leading" spacing={0} colorScheme="dark" frame={fill}>
      <BigNumber theme={look.theme} size={56} value={glasses} />
      <Text font="caption" bold shadow={lift}>{`of ${GOAL} today`}</Text>
      <Spacer />
      <HStack>
        <Spacer />
        <RoundButton theme={look.theme} size={42} systemImage="plus" label="Add a glass" intent={{ action: "add" }} />
      </HStack>
    </VStack>
  );
}

function Week({ date }: WidgetProps) {
  const { glasses, week, streak } = useDays(date);
  return (
    <HStack alignment="top" spacing={16} colorScheme="dark" frame={fill}>
      <VStack alignment="leading" spacing={2}>
        <Text font="headline" fontWeight="heavy">This week</Text>
        <Text font="caption" bold shadow={lift}>{streak > 0 ? inARow(streak) : `${GOAL} a day`}</Text>
        <Spacer />
        <HStack spacing={12}>
          <BigNumber theme={look.theme} size={54} value={glasses} />
          <RoundButton theme={look.theme} size={38} systemImage="plus" label="Add a glass" intent={{ action: "add" }} />
        </HStack>
      </VStack>
      <HStack alignment="bottom" spacing={8} frame={{ maxWidth: "infinity", maxHeight: "infinity", alignment: "bottomTrailing" }}>
        {week.map((day, i) => (
          <VStack key={day.id} spacing={4}>
            {/* The goal, and how far up it the day got. */}
            <ZStack alignment="bottom" frame={{ width: 18, height: 88 }}>
              <RoundedRectangle cornerRadius={7} fill="white/16" />
              {day.glasses > 0 ? (
                <RoundedRectangle cornerRadius={7} fill={i === 6 ? highlight : text}
                  frame={{ width: 18, height: 14 + Math.min(day.glasses / GOAL, 1) * 74 }} />
              ) : null}
            </ZStack>
            <Text font="caption2" bold shadow={lift}>{day.letter}</Text>
          </VStack>
        ))}
      </HStack>
    </HStack>
  );
}

const Water = ({ date }: WidgetProps) => <Backdrop {...look} level={useDays(date).level} />;

// The count starts over at midnight: an entry then.
const timeline = ({ now }: { now: Date }) => [{ date: now }, { date: startOfTomorrow() }];
const actions = { add: () => void addGlasses(1) };

export const widgets = defineWidgets({
  today: { render: Today, background: Water, timeline, actions },
  week: { render: Week, background: Water, timeline, actions },
});
