import { ProfileWizard, type WizardSearch } from "@/components/profile/wizard";

export default async function OnboardingPage({ searchParams }: { searchParams: Promise<WizardSearch> }) {
  return <ProfileWizard route="/onboarding" search={await searchParams} />;
}
