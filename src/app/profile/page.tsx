import { ProfileWizard, type WizardSearch } from "@/components/profile/wizard";

export default async function ProfilePage({ searchParams }: { searchParams: Promise<WizardSearch> }) {
  return <ProfileWizard route="/profile" search={await searchParams} />;
}
