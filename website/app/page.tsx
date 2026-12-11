import { AwakeDemo } from "@/components/AwakeDemo";
import { Faq } from "@/components/Faq";
import { FinalCta, Footer } from "@/components/Footer";
import { Hero } from "@/components/Hero";
import { HowItWorks } from "@/components/HowItWorks";
import { Install } from "@/components/Install";
import { Nav } from "@/components/Nav";
import { OpenSource } from "@/components/OpenSource";
import { PhoneChat } from "@/components/PhoneChat";
import { Safety } from "@/components/Safety";
import { WorksWith } from "@/components/WorksWith";

export default function Home() {
  return (
    <>
      <Nav />
      <main id="top">
        <Hero />
        <WorksWith />
        <HowItWorks />
        <AwakeDemo />
        <PhoneChat />
        <Safety />
        <OpenSource />
        <Install />
        <Faq />
        <FinalCta />
      </main>
      <Footer />
    </>
  );
}
