// Saved stories: records of the "story" type (manifest.json "data"), kept with
// useCollection and synced to the person's atproto account. A story's record id
// is its Hacker News id, so saving it twice keeps one.
import { useCollection, collection } from "swiftjsx";
import type { Story } from "./api";

/** Saved stories, the last saved first. */
export function useSavedStories(): Story[] {
  return useCollection("story")
    .items.slice()
    .sort((a, b) => b.value.savedAt.localeCompare(a.value.savedAt))
    .map(({ id, value }) => ({
      id,
      title: value.title,
      url: value.url ?? null,
      author: value.author,
      points: value.points,
      comments: value.comments,
      createdAt: new Date(value.createdAt).getTime(),
      text: value.text ?? null,
    }));
}

export const useIsSaved = (id: string) => useCollection("story").get(id) !== undefined;

export function toggleSaved(story: Story) {
  const saved = collection("story");
  if (saved.get(story.id)) return saved.remove(story.id);
  const { id, url, text, createdAt, ...rest } = story;
  saved.put(id, {
    ...rest,
    createdAt: new Date(createdAt).toISOString(),
    savedAt: new Date().toISOString(),
    ...(url ? { url } : {}),
    ...(text ? { text } : {}),
  });
}
