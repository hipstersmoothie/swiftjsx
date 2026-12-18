// Home Screen widgets. A gadget declares them in manifest.json ("widgets":
// [{ id, title, families }]) and exports them from its main file:
//
//   export const widgets = defineWidgets({
//     today: { render: TodayWidget, timeline, actions: { add: () => … } },
//   });
//
// The host renders each widget ahead of time in the gadget's sandbox (its own
// storage), and the widget extension draws the result: no JavaScript runs in
// the widget, so only what's on screen at render time counts: canvases, shader
// effects and 3D scenes are drawn then, as they look at that moment. No state that
// changes later, no animations, no scrolling or text fields; buttons are
// <WidgetButton intent={{ action, args }}>, which run an action below.
import type { ReactNode } from "react";
import type { Fill } from "./components";

export type WidgetFamily = "small" | "medium" | "large";

/** What the host passes when it renders a widget's timeline. */
export type WidgetContext = {
  family: WidgetFamily;
  /** The widget's size in points (the phone's). */
  width: number;
  height: number;
  /** When the timeline is rendered. */
  now: Date;
};

/** Props of a widget's render function: the context, the entry's date, and the entry's props. */
export type WidgetProps<P = {}> = WidgetContext & { date: Date } & P;

/** One entry of a timeline: shown from `date` until the next entry. */
export type WidgetEntry<P = {}> = { date: Date; props?: P };

export type WidgetDefinition<P = {}> = {
  /** Draws one entry. */
  render: (props: WidgetProps<P>) => ReactNode;
  /**
   * What's behind it, edge to edge: a color or gradient, or a function (with
   * render's props) that draws anything: a MeshGradient, a Canvas, a photo, a
   * shape with an `effect`. Without it, the system's white or black.
   */
  background?: Fill | ((props: WidgetProps<P>) => ReactNode);
  /** false: `render` draws to the widget's edges too, not inside the phone's margins (about 16 points). */
  margins?: boolean;
  /**
   * The entries to show over time (at most 24), like one per hour, or one at
   * midnight when "today" changes. Without it, one entry for now. The host
   * renders again when the last one is due, and after the gadget's data changes.
   */
  timeline?: (context: WidgetContext) => WidgetEntry<P>[] | Promise<WidgetEntry<P>[]>;
  /**
   * What `<WidgetButton intent={{ action: "name", args }}>` runs, by name, in
   * the gadget (with its storage) when the button is tapped; then the widget is
   * drawn again. Save changes to storage (localStorage, a persisted store).
   */
  actions?: Record<string, (args: any) => void | Promise<void>>;
};

/** Types a gadget's widgets (it returns them unchanged). Each key is a widget id from manifest.json. */
export function defineWidgets<T extends Record<string, WidgetDefinition<any>>>(widgets: T): T {
  return widgets;
}
