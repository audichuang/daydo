-- void:allow-destructive
DROP INDEX `oauthRefresh_familyId_idx`;--> statement-breakpoint
CREATE INDEX `oauthRefresh_live_family_idx` ON `oauthRefresh` (`familyId`) WHERE "oauthRefresh"."revokedAt" is null;