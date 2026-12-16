import { Suspense } from "react";
import SignIn from "./SignIn";

export const metadata = { title: "Sign in · Compartmentalize" };

export default function Page() {
  return (
    <Suspense>
      <SignIn />
    </Suspense>
  );
}
