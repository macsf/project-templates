// @if build
import buildInfo from "@/lib/build-info.json";

const label = buildInfo.label;
// @endif
// @if semver
const label = `v${process.env.NEXT_PUBLIC_APP_VERSION}`;
// @endif

export function AppFooter() {
  return (
    <footer className="pointer-events-none fixed bottom-1 right-2 text-xs text-muted-foreground">
      {label}
    </footer>
  );
}
