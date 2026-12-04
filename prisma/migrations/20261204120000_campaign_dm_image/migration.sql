-- Additive only: an optional image sent after a campaign's reveal message,
-- and where each send of it ended up.
ALTER TABLE "Automation" ADD COLUMN "dmImageUrl" TEXT;
ALTER TABLE "DmLog" ADD COLUMN "imageSentAt" TIMESTAMP(3);
ALTER TABLE "DmLog" ADD COLUMN "imageError" TEXT;
