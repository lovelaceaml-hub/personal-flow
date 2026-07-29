# Polish quality samples (SYNTHETIC + text-only transcripts)

Cleanup of raw dictation transcripts by each candidate model. For Anthony:
read the five RAW blocks, then judge whether each model's cleanup kept the
meaning, dropped the fillers, and resolved the self-corrections.

## short

**RAW:** Sounds good. See you at seven.

**qwen3-4b:** Sounds good. See you at seven.

**llama-1b:** "See you at seven."

**qwen25-1.5b:** See you at seven.

## medium

**RAW:** Um so I was thinking we should um move the meeting to Thursday. No wait, actually let's do Friday morning instead because uh Thursday is already completely packed.

**qwen3-4b:** I was thinking we should move the meeting to Thursday. No, let's do Friday morning instead because Thursday is already completely packed.

**llama-1b:** It seems like you've got a few points to make regarding the meeting time. Let's move the meeting to Friday morning instead, as it will allow us to accommodate the other commitments without overcommitting.

**qwen25-1.5b:** So, we should move the meeting to Friday morning instead. Thursday is already completely packed.

## long

**RAW:** Okay, so here is the plan for the week. On Monday morning, I need to finish the billing report and send it to the team before the 10 o'clock meeting. Then in the afternoon, I want to review the new claims that came in over the weekend because some of them looked incomplete. On Tuesday, um, I have the training session with the new hire, so I should prepare the checklist tonight. Wednesday is mostly open, which means I can finally catch up on the documentation I keep postponing. And then on Thursday and Friday, I want to focus on the project work, testing the dictation pipeline end to end, and writing down anything that still feels slow or unreliable so we can fix it next week.

**qwen3-4b:** Okay, here's the plan for the week. On Monday morning, finish the billing report and send it to the team before the 10 o'clock meeting. In the afternoon, review the new claims that came in over the weekend because some of them looked incomplete. On Tuesday, have the training session with the new hire, so prepare the checklist tonight. Wednesday is mostly open, meaning catch up on the documentation being postponed. On Thursday and Friday, focus on project work, testing the dictation pipeline end to end, and document anything that still feels slow or unreliable so we can fix it next week.

**llama-1b:** Monday morning, I need to finish the billing report and send it to the team before the 10 o'clock meeting. Then in the afternoon, I want to review the new claims that came in over the weekend because some of them looked incomplete.

Tuesday, I have the training session with the new hire, so I should prepare the checklist tonight.

Wednesday is mostly open, which means I can finally catch up on the documentation I keep postponing.

Thursday and Friday, I want to focus on the project work, testing the dictation pipeline end to end, and writing down anything that still feels slow or unreliable so we can fix it next week.

**qwen25-1.5b:** On Monday morning, I need to finish the billing report and send it to the team before the 10 o'clock meeting. In the afternoon, I want to review the new claims that came in over the weekend because some of them looked incomplete. On Tuesday, I have the training session with the new hire, so I should prepare the checklist tonight. On Wednesday, I have the documentation to catch up on. On Thursday and Friday, I want to focus on the project work, testing the dictation pipeline end to end, and writing down anything that still feels slow or unreliable so we can fix it next week.

## extra-email

**RAW:** hey um can you send me the the updated invoice for for the johnson account i think the total was wrong it said three hundred no wait three thousand and fifty dollars and it should be three thousand five hundred thanks

**qwen3-4b:** Hey, can you send me the updated invoice for the Johnson account? I think the total was wrong. It said three hundred—no, three thousand and fifty dollars—and it should be three thousand five hundred dollars. Thanks.

**llama-1b:** Here is the cleaned text:

"Hey, can you send me the updated invoice for the Johnson account? I think the total was wrong. It said three hundred, no wait, three thousand and fifty dollars. It should be three thousand five hundred, thanks."

**qwen25-1.5b:** Hey, can you send me the updated invoice for the Johnson account? I think the total was wrong. It said three hundred, no wait, three thousand and fifty dollars. It should be three thousand five hundred, thanks.

## extra-note

**RAW:** note to self um pick up the dry cleaning tomorrow before work and uh also need to call the dentist to move my appointment from tuesday to to thursday afternoon because the team meeting got moved

**qwen3-4b:** Note to self: Pick up the dry cleaning tomorrow before work and call the dentist to move my appointment from Tuesday to Thursday afternoon because the team meeting got moved.

**llama-1b:** "Note to self: Pick up dry cleaning tomorrow before work. Also need to call the dentist to reschedule my appointment from Tuesday to Thursday afternoon due to the team meeting being moved."

**qwen25-1.5b:** Note to self: Pick up the dry cleaning tomorrow before work. Also need to call the dentist to move my appointment from Tuesday to Thursday afternoon because the team meeting got moved.
