import Foundation
import Testing
@testable import PersonalFlowContracts

/// What people say and the layout they should get. All of it is synthetic.
@Suite("Dictated layout")
struct DictatedLayoutTests {
    private func format(_ said: String, isEmail: Bool = false, to destination: FormattingDestination = .plain) -> String {
        TextPipeline.formattedPass(said, vocab: [], smart: true, isEmail: isEmail, destination: destination).text
    }

    @Test("Spoken structure becomes layout", arguments: [
        ("Bullet point buy milk. Bullet point call Sam.",
         "- Buy milk\n- Call Sam"),
        ("bullet point buy milk bullet point call Sam",
         "- Buy milk\n- Call Sam"),
        ("Things to pack bullet point socks bullet point shoes",
         "Things to pack:\n- Socks\n- Shoes"),
        ("Here is what I need. Bullet point, eggs. Bullet point, 2 pounds of rice. Bullet point, $5 in cash.",
         "Here is what I need.\n- Eggs\n- 2 pounds of rice\n- $5 in cash"),
        ("Bullet point milk and bullet point eggs",
         "- Milk\n- Eggs"),
        ("Bullet point milk next item eggs next item bread",
         "- Milk\n- Eggs\n- Bread"),
        ("Bullet point call Sam. Bullet point buy milk. End list. See you at 5.",
         "- Call Sam\n- Buy milk\n\nSee you at 5."),
        ("Bullet point call Sam. Bullet point buy milk. Thanks for your help.",
         "- Call Sam\n- Buy milk\n\nThanks for your help."),
        ("Bullet point apples bullet point pears new paragraph thanks again",
         "- Apples\n- Pears\n\nThanks again"),
        ("First item bullet point second item",
         "First item:\n- Second item"),
        ("Bullet point Sam said \"yes\" on Monday. Bullet point email sam@example.com today.",
         "- Sam said \"yes\" on Monday\n- Email sam@example.com today"),
        ("Bullet point groceries sub bullet milk sub bullet eggs bullet point errands",
         "- Groceries\n  - Milk\n  - Eggs\n- Errands"),
        ("Number one fruit. Bullet point apples. Bullet point pears. Number two vegetables. Bullet point carrots.",
         "1. Fruit\n   - Apples\n   - Pears\n2. Vegetables\n   - Carrots"),
        ("Checkbox call the bank. Checkbox pay rent.",
         "- [ ] Call the bank\n- [ ] Pay rent"),
        ("Checklist item call Sam checklist item buy milk",
         "- [ ] Call Sam\n- [ ] Buy milk"),
        ("To-do list: call Sam, send the notes and get milk.",
         "To-do list:\n- [ ] Call Sam\n- [ ] Send the notes\n- [ ] Get milk"),
        ("Start a checklist. Call Sam. Email Bob. Buy milk.",
         "- [ ] Call Sam\n- [ ] Email Bob\n- [ ] Buy milk"),
        ("Make a checklist for the trip: passport, tickets and cash.",
         "Checklist for the trip:\n- [ ] Passport\n- [ ] Tickets\n- [ ] Cash"),
        ("Number one, call Sam. Number two, take 2 pills. Number three, rest.",
         "1. Call Sam\n2. Take 2 pills\n3. Rest"),
        ("number one take two pills number two drink water",
         "1. Take two pills\n2. Drink water"),
        ("Step one, open the app. Step two, tap settings.",
         "1. Open the app\n2. Tap settings"),
        ("Step 1: open the app. Step 2: tap Settings. Step 3: wait 30 seconds.",
         "1. Open the app\n2. Tap Settings\n3. Wait 30 seconds"),
        ("First, go to the second floor. Second, turn left. Third, knock twice.",
         "1. Go to the second floor\n2. Turn left\n3. Knock twice"),
        ("First, call Sam. Second, send notes. Third, buy milk. Thanks for your help.",
         "1. Call Sam\n2. Send notes\n3. Buy milk\n\nThanks for your help."),
        ("First, call Sam. Second, send notes. Finally, buy milk.",
         "1. Call Sam\n2. Send notes\n3. Buy milk"),
        ("First, preheat the oven. Then, mix the flour. Finally, bake for 20 minutes.",
         "1. Preheat the oven\n2. Mix the flour\n3. Bake for 20 minutes"),
        ("To reset it. First, unplug the router. Next, wait 30 seconds. Then plug it back in. Finally, check the light. Let me know if it works.",
         "To reset it.\n1. Unplug the router\n2. Wait 30 seconds\n3. Plug it back in\n4. Check the light\n\nLet me know if it works."),
        ("we need three things one the projector two the cables three the schedule for sunday",
         "we need three things:\n1. The projector\n2. The cables\n3. The schedule for sunday"),
        ("We need 3 things: 1. the projector 2. the cables 3. the schedule",
         "We need 3 things:\n1. The projector\n2. The cables\n3. The schedule"),
        ("Hey Sam. We need two things. One, the projector. Two, the cables.",
         "Hey Sam. We need two things:\n1. The projector\n2. The cables"),
        ("First buy milk second call Sam third go home",
         "1. Buy milk\n2. Call Sam\n3. Go home"),
        ("Shopping list: apples, pears, plums and milk. Can you get those today?",
         "Shopping list:\n- Apples\n- Pears\n- Plums\n- Milk\n\nCan you get those today?"),
        ("Can you help tonight? Shopping list: 2 pounds of beef, 1 onion, and mac and cheese.",
         "Can you help tonight?\n\nShopping list:\n- 2 pounds of beef\n- 1 onion\n- Mac and cheese"),
        ("Shopping list. Apples, pears, and milk.",
         "Shopping list:\n- Apples\n- Pears\n- Milk"),
        ("Shopping list colon apples comma pears comma and milk",
         "Shopping list:\n- Apples\n- Pears\n- Milk"),
        ("Agenda: review the July 4, 2026 budget, hire a designer, and plan the retreat.",
         "Agenda:\n- Review the July 4, 2026 budget\n- Hire a designer\n- Plan the retreat"),
        ("Action items: Sam sends the report by 5 p.m., Ann books the room, and Bob calls 702-555-0142.",
         "Action items:\n- Sam sends the report by 5 p.m.\n- Ann books the room\n- Bob calls 702-555-0142"),
        ("Things to buy: 2 pencils, 3 pens and 1 ruler.",
         "Things to buy:\n- 2 pencils\n- 3 pens\n- 1 ruler"),
        ("Bullet point buy milk. Bullet point buy eggs. Scratch that. Bullet point buy bread.",
         "- Buy milk\n- Buy bread"),
        ("bullet point buy milk bullet point buy eggs scratch that bullet point buy bread",
         "- Buy milk\n- Buy bread"),
        ("Bullet point buy milk. Bullet point buy eggs, scratch that, buy bread.",
         "- Buy milk\n- Buy bread"),
        ("First, buy milk. Second, buy eggs. Scratch that. Second, buy bread.",
         "1. Buy milk\n2. Buy bread"),
        ("Shopping list: apples, pears, scratch that, plums and milk.",
         "Shopping list:\n- Apples\n- Plums\n- Milk"),
        ("Let's start. New paragraph Are you ready question mark",
         "Let's start.\n\nAre you ready?"),
        ("Hello new line Thanks",
         "Hello\nThanks"),
        ("Heading: Budget. We are over by 10%. Heading: Staffing. We need two people.",
         "Budget\n\nWe are over by 10%.\n\nStaffing\n\nWe need two people."),
        ("Heading. Budget. We are over by 10%.",
         "Budget\n\nWe are over by 10%."),
        ("new heading next steps new line bullet point call Sam bullet point sign the lease",
         "Next steps\n\n- Call Sam\n- Sign the lease"),
        ("The first quarter went well and the team is happy with the results we got from the new site. Everyone worked hard on it. On another note, the office move is set for May 3. Please pack your desk by Friday.",
         "The first quarter went well and the team is happy with the results we got from the new site. Everyone worked hard on it.\n\nOn another note, the office move is set for May 3. Please pack your desk by Friday."),
        ("He said quote I'm done unquote and left",
         "He said \"I'm done\" and left"),
        ("She asked open quote are you coming question mark close quote yesterday",
         "She asked \"are you coming?\" yesterday"),
        ("Send it to user@example.com. New line Thanks.",
         "Send it to user@example.com.\nThanks."),
        ("Open https://example.com/a_b. New paragraph Then call me.",
         "Open https://example.com/a_b.\n\nThen call me."),
        ("Okay team. Three things. First, finish the report. Second, book the room for 12 people. Third, send the invite by 3 p.m. Let me know if you have questions.",
         "Okay team. Three things:\n1. Finish the report\n2. Book the room for 12 people\n3. Send the invite by 3 p.m.\n\nLet me know if you have questions."),
        ("Hi everyone. New paragraph. Here are the updates. Bullet point. The site is live. Bullet point. Sales are up 12.5%. New paragraph. Talk soon.",
         "Hi everyone.\n\nHere are the updates:\n- The site is live\n- Sales are up 12.5%\n\nTalk soon."),
        ("bullet point rent $1,250 bullet point power $84.50 bullet point internet $60",
         "- Rent $1,250\n- Power $84.50\n- Internet $60"),
        ("Bullet point January 3, 2027 kickoff. Bullet point February 10 review.",
         "- January 3, 2027 kickoff\n- February 10 review"),
        ("Bullet point iPhone case. Bullet point eBay return.",
         "- iPhone case\n- eBay return"),
        ("Bullet point call Dr. Smith at 9 a.m. Bullet point call St. Rose at 702-555-0142.",
         "- Call Dr. Smith at 9 a.m.\n- Call St. Rose at 702-555-0142"),
        ("Number 1, take 5 mg at 8 am. Number 2, take 10 mg at 9 pm.",
         "1. Take 5 mg at 8 am\n2. Take 10 mg at 9 pm"),
        ("Number 1 take 2 pills number 2 drink 3 cups of water",
         "1. Take 2 pills\n2. Drink 3 cups of water"),
        ("Packing list: 3 shirts, 2 pairs of pants, socks, and a hat. We leave at 6.",
         "Packing list:\n- 3 shirts\n- 2 pairs of pants\n- Socks\n- A hat\n\nWe leave at 6."),
        ("Grocery list: milk, eggs, bread and peanut butter and jelly.",
         "Grocery list:\n- Milk\n- Eggs\n- Bread\n- Peanut butter and jelly"),
        ("Meeting notes. Attendees: Sam, Ann, and Bob. New paragraph. Decisions. Bullet point, move the launch to June 5. Bullet point, hire two designers. New paragraph. Action items: Sam drafts the plan, Ann calls the vendor, and Bob books the room.",
         "Meeting notes. Attendees: Sam, Ann, and Bob.\n\nDecisions.\n- Move the launch to June 5\n- Hire two designers\n\nAction items:\n- Sam drafts the plan\n- Ann calls the vendor\n- Bob books the room"),
        ("First of all, call the bank. Second of all, cancel the card.",
         "1. Call the bank\n2. Cancel the card"),
        ("Make a numbered list: wash the car, mow the lawn and call Mom.",
         "1. Wash the car\n2. Mow the lawn\n3. Call Mom"),
        ("Numbered list. Wash the car. Mow the lawn. End list. That's all for today.",
         "1. Wash the car\n2. Mow the lawn\n\nThat's all for today."),
        ("First, call Sam. Second, email Bob. End of list. The rest can wait.",
         "1. Call Sam\n2. Email Bob\n\nThe rest can wait."),
        ("checkbox buy stamps checkbox mail 3 letters end list talk to you soon",
         "- [ ] Buy stamps\n- [ ] Mail 3 letters\n\nTalk to you soon"),
        ("checkbox buy stamps checkbox mail 3 letters. End list. Talk to you soon.",
         "- [ ] Buy stamps\n- [ ] Mail 3 letters\n\nTalk to you soon."),
        ("Bullet point first draft due Monday. Bullet point second draft due Friday.",
         "- First draft due Monday\n- Second draft due Friday"),
        ("New heading Budget. We spent $4,000. New heading Hiring. Two offers are out.",
         "Budget\n\nWe spent $4,000.\n\nHiring\n\nTwo offers are out."),
        ("Bullet point one egg. Bullet point two cups of flour. Bullet point three tablespoons of sugar.",
         "- One egg\n- Two cups of flour\n- Three tablespoons of sugar"),
        ("Bullet point buy eggs comma milk and bread. Bullet point call Sam.",
         "- Buy eggs, milk and bread\n- Call Sam"),
        ("1. get milk 2. call Sam 3. read notes",
         "1. Get milk\n2. Call Sam\n3. Read notes"),
        ("Two things: call Sam and email Bob.",
         "Two things:\n1. Call Sam\n2. Email Bob"),
        ("Bullet point call Sam. New line. Bullet point call Ann.",
         "- Call Sam\n- Call Ann"),
        ("Bullet point call Sam. New line. That is it.",
         "- Call Sam\nThat is it."),
        ("bullet point milk next bullet point eggs next bullet point 12 rolls",
         "- Milk\n- Eggs\n- 12 rolls"),
        ("bullet point one is price bullet point two is speed",
         "- One is price\n- Two is speed"),
        ("Okay so bullet point fix the login bug bullet point ship version 2.1 bullet point tell Ann",
         "Okay so:\n- Fix the login bug\n- Ship version 2.1\n- Tell Ann"),
        ("Bullet point: the van needs gas. Bullet point: the van needs tires. It should be done by Friday.",
         "- The van needs gas.\n- The van needs tires. It should be done by Friday."),
        ("Number one, eggs. Number two, milk. New paragraph. Then we can talk about 2 other things.",
         "1. Eggs\n2. Milk\n\nThen we can talk about 2 other things."),
        ("Item one: laptops, 4 units. Item two: monitors, 6 units.",
         "1. Laptops, 4 units\n2. Monitors, 6 units"),
        ("Reading list: Dune, Emma, and 1984.",
         "Reading list:\n- Dune\n- Emma\n- 1984"),
        ("Things to do today: pick up 2 packages, call 702-555-0142, and pay $45.50.",
         "Things to do today:\n- Pick up 2 packages\n- Call 702-555-0142\n- Pay $45.50"),
        ("Here is my grocery list: eggs, milk and 3 lemons.",
         "Here is my grocery list:\n- Eggs\n- Milk\n- 3 lemons"),
        ("To-do list: mow the lawn; wash the car, inside and out; call Mom.",
         "To-do list:\n- [ ] Mow the lawn\n- [ ] Wash the car, inside and out\n- [ ] Call Mom"),
        ("Write a bulleted list of apples, pears and plums.",
         "- Apples\n- Pears\n- Plums"),
        ("Checkbox. Renew passport. Checkbox. Book flights for June 3 to 10.",
         "- [ ] Renew passport\n- [ ] Book flights for June 3 to 10"),
        ("Hey Ann. New line. Can you bring: bullet point plates bullet point cups",
         "Hey Ann.\nCan you bring:\n- Plates\n- Cups"),
        ("First, take 5 mg. Second, take 10 mg. Third, take 15 mg.",
         "1. Take 5 mg\n2. Take 10 mg\n3. Take 15 mg"),
        ("Bullet point first. Bullet point second.",
         "- First\n- Second"),
        ("Bullet point why is it late? Bullet point who owns it?",
         "- Why is it late?\n- Who owns it?"),
        ("bullet point call Sam period bullet point call Ann period",
         "- Call Sam\n- Call Ann"),
        ("The plan. Step one: buy 2 tickets. Step two: pack 1 bag. Step three: leave at 6:30.",
         "The plan.\n1. Buy 2 tickets\n2. Pack 1 bag\n3. Leave at 6:30"),
        ("Bullet point indented bullet milk",
         "- Milk"),
        ("bullet point fruit indented bullet 2 apples indented bullet 3 pears bullet point bread",
         "- Fruit\n  - 2 apples\n  - 3 pears\n- Bread"),
        ("Please add open paren if needed close paren at the end.",
         "Please add (if needed) at the end."),
        ("We agreed on this. Bullet point Sam pays $20 comma Ann pays $30. Bullet point we split the rest.",
         "We agreed on this.\n- Sam pays $20, Ann pays $30\n- We split the rest"),
        ("Things to buy number one eggs number two milk",
         "Things to buy:\n1. Eggs\n2. Milk"),
        ("Sub bullet milk sub bullet eggs",
         "- Milk\n- Eggs"),
        ("bullet point take 5 mg at 8 colon 30",
         "- Take 5 mg at 8:30"),
        ("And I quote we will not pay end quote.",
         "And I \"we will not pay\"."),
        ("First, buy 2 apples. Second, buy 3 pears. Can you do that by 5?",
         "1. Buy 2 apples\n2. Buy 3 pears\n\nCan you do that by 5?"),
        ("Scratch that.",
         ""),
        ("new line",
         ""),
        ("Meet at two scratch that Meet at three.",
         "Meet at three."),
        ("Shopping list: apples, pears and milk. New paragraph. Bullet point call Sam. Bullet point call Ann.",
         "Shopping list:\n- Apples\n- Pears\n- Milk\n\n- Call Sam\n- Call Ann"),
        ("The total is $1,250.75. New line. The deposit is $300.",
         "The total is $1,250.75.\nThe deposit is $300."),
        ("Bullet point see https://example.com/a. Bullet point ask \"is a new line ok?\"",
         "- See https://example.com/a\n- Ask \"is a new line ok?\""),
        ("Are you coming question mark",
         "Are you coming?"),
        ("New line. Only sentence.",
         "Only sentence."),
        ("Make a numbered list: 1,000 boxes; 2.5 pounds.",
         "1. 1,000 boxes\n2. 2.5 pounds"),
        ("Make a numbered list apples; bananas; milk.",
         "1. Apples\n2. Bananas\n3. Milk"),
        ("Shopping list: 3.14 pies, milk, and bread.",
         "Shopping list:\n- 3.14 pies\n- Milk\n- Bread"),
        ("Steps: 1) get milk 2) call Sam",
         "Steps:\n1. Get milk\n2. Call Sam"),
        ("My list: number one pack bags number two check tickets",
         "My list:\n1. Pack bags\n2. Check tickets"),
        ("One, pack bags. Two, check tickets.",
         "1. Pack bags\n2. Check tickets"),
        ("Create a checklist: call Sam, send notes and get milk.",
         "- [ ] Call Sam\n- [ ] Send notes\n- [ ] Get milk"),
        ("First, buy milk. Second, let me know.",
         "1. Buy milk\n2. Let me know"),
        ("Hey, quick update. The demo went well. Number one, they liked the price of $49.99. Number two, they want 3 more seats. Number three, they need it by January 15, 2027. I'll send the contract tonight.",
         "Hey, quick update. The demo went well.\n1. They liked the price of $49.99\n2. They want 3 more seats\n3. They need it by January 15, 2027\n\nI'll send the contract tonight."),
        ("Today's agenda: welcome, budget review at 9:15, and questions at 10.",
         "Today's agenda:\n- Welcome\n- Budget review at 9:15\n- Questions at 10"),
        ("Guest list: Sam, Ann, Bob and the twins. Dinner starts at 7.",
         "Guest list:\n- Sam\n- Ann\n- Bob\n- The twins\n\nDinner starts at 7."),
        ("Next steps: send the quote by 5 p.m., call Ann, and wait.",
         "Next steps:\n- Send the quote by 5 p.m.\n- Call Ann\n- Wait"),
        ("Five things: rent, food, gas, phone, and fun.",
         "Five things:\n1. Rent\n2. Food\n3. Gas\n4. Phone\n5. Fun"),
        ("Bullet point the first thing is price. Bullet point the second thing is speed.",
         "- The first thing is price\n- The second thing is speed"),
        ("First, open the lid. Second, press the button twice. Then wait.",
         "1. Open the lid.\n2. Press the button twice. Then wait."),
        ("Step one, mix 2 cups of flour and 1 cup of milk. Step two, bake at 350 for 25 minutes. Step three, cool for 10.",
         "1. Mix 2 cups of flour and 1 cup of milk\n2. Bake at 350 for 25 minutes\n3. Cool for 10"),
        ("Ingredients: 2 cups of flour, 1 cup of milk, 3 eggs, and salt and pepper.",
         "Ingredients:\n- 2 cups of flour\n- 1 cup of milk\n- 3 eggs\n- Salt and pepper"),
        ("bullet point temperature minus 5 bullet point wind 12 miles per hour",
         "- Temperature minus 5\n- Wind 12 miles per hour"),
        ("checkbox pay $1,200 rent by the 1st checkbox cancel the $9.99 plan",
         "- [ ] Pay $1,200 rent by the 1st\n- [ ] Cancel the $9.99 plan"),
        ("number one pick up Ann at 5:30 number two dinner at 7 number three movie at 9:15",
         "1. Pick up Ann at 5:30\n2. Dinner at 7\n3. Movie at 9:15"),
        ("Sam, here is my list. Bullet point milk. New bullet eggs. Next bullet, bread.",
         "Sam, here is my list:\n- Milk\n- Eggs\n- Bread"),
        ("Make a bulleted list [[PF_SNIP_0]]; milk",
         "- [[PF_SNIP_0]]\n- Milk"),
        ("Hello. New paragraph Thanks again.",
         "Hello.\n\nThanks again."),
        ("Checklist item call Sam. Checklist item buy milk.",
         "- [ ] Call Sam\n- [ ] Buy milk"),
        ("Heading: Shopping. Buy milk.",
         "Shopping\n\nBuy milk."),
        ("Send to user@example.com. New line Thanks.",
         "Send to user@example.com.\nThanks."),
        ("Meet at two. Scratch that. Meet at three.",
         "Meet at three."),
        ("Here are the updates. First, we hired Ann. Second, we moved. Let me know if you have questions.",
         "Here are the updates:\n1. We hired Ann\n2. We moved\n\nLet me know if you have questions."),
        ("I have two questions. First, is the van booked? Second, who is driving?",
         "I have two questions:\n1. Is the van booked?\n2. Who is driving?"),
        ("Three things. First, I need the report by 5. Second, I need 2 chairs. Third, I will be late.",
         "Three things:\n1. I need the report by 5\n2. I need 2 chairs\n3. I will be late"),
        ("Bullet point 2 eggs. Bullet point 1 onion. Bullet point 3 cups of rice.",
         "- 2 eggs\n- 1 onion\n- 3 cups of rice"),
        ("Number one, 2 eggs. Number two, 1 onion.",
         "1. 2 eggs\n2. 1 onion"),
        ("Number one 1 egg number two 2 onions",
         "1. 1 egg\n2. 2 onions"),
        ("bullet point minus 4 degrees bullet point $5 million",
         "- Minus 4 degrees\n- $5 million"),
        ("Checkbox pay €20. Checkbox pay £30.",
         "- [ ] Pay €20\n- [ ] Pay £30"),
        ("Step one, wait 10 seconds. Step two, wait 20 seconds. New paragraph. Call 911 if it fails.",
         "1. Wait 10 seconds\n2. Wait 20 seconds\n\nCall 911 if it fails."),
        ("Shopping list: 2 apples, 3 pears, and 1,000 grapes.",
         "Shopping list:\n- 2 apples\n- 3 pears\n- 1,000 grapes"),
        ("Bullet point room 4. Bullet point room 5. New line. Bring 6 chairs.",
         "- Room 4\n- Room 5\nBring 6 chairs."),
    ])
    func formats(_ said: String, _ expected: String) {
        #expect(format(said) == expected)
        #expect(format(expected) == expected, "Formatting twice changes nothing.")
    }

    @Test("Prose stays prose", arguments: [
        "Hi Sam, thanks for the report. I'll review it tonight. Best, Anthony",
        "We need milk, eggs and bread.",
        "First we go to the bank, then we pick up lunch, and finally we head home.",
        "First, I want to thank the team. Second, I think we should hire. Third, we need a budget.",
        "First I went home. Then I ate dinner. Finally I slept.",
        "I came first and my friend came second today.",
        "First, thank you. I'll be back in a second, okay?",
        "We won first place, second place and third place.",
        "First place goes to Sam. Second place goes to Ann. Third place goes to Bob.",
        "First graders eat at 11. Second graders eat at 12. Third graders eat at 1.",
        "Second call was at ten. First call was at nine.",
        "First call was at nine. Second call was at ten.",
        "One cup and two spoons.",
        "One, two, three, go.",
        "We need three things for dinner tonight and I have no idea what they are.",
        "The recipe takes one onion two carrots and three potatoes.",
        "Ingredients one onion two carrots three potatoes",
        "The list has one apple two pears three plums",
        "Things to buy 1 onion 2 carrots 3 potatoes",
        "A bullet point is useful.",
        "Add another bullet point about cost",
        "I like bullet point lists.",
        "Click each checkbox to continue.",
        "Please check box three on the form.",
        "Check box 3 on the form.",
        "Heading home now. See you soon.",
        "Heading to the store. Need anything?",
        "Heading out at 5. Call me.",
        "He is our number one fan and my number two guy.",
        "She ranked number one and he ranked number two.",
        "Press number one for sales and number two for support.",
        "Step one is done and step two is next.",
        "I need a new line of credit.",
        "We launched our new line today.",
        "Can you send me a quote for the roof by the end of the quarter?",
        "My quote unquote friend forgot.",
        "He is not on the list: he left, she stayed, and we moved on.",
        "Create a checklist with your team, review it, and send it to me.",
        "Put it at the end of the list.",
        "The next item on the agenda is lunch.",
        "On another note, call me.",
        "I bought apples, pears, and milk. Then I went home.",
        "Meet me at 1. 2 people are coming. 3 left.",
        "Version 1. 2. Release notes.",
        "let value = new line",
        "Say \"bullet point\" in the example.",
        "Take one tablet at 8 a.m. and two tablets at 9 p.m.",
        "My phone number is 702-555-0142 and my address is 12 Main Street.",
        "- apples\n- bananas",
        "1. Already formatted\n2. Second item",
        "First, let's go over the budget. We spent 10% more than planned. That is a problem.",
        "On the one hand it is cheap. On the other hand it is slow. Two people complained.",
        "One of us should go. Two is better. Three is a crowd.",
        "I have two questions about the invoice and one about the contract.",
        "My to-do list is long, so let's talk tomorrow, Friday, or next week.",
        "The shopping list is on the fridge, next to the calendar and the photo.",
        "Make a list of everyone who is coming and send it to me.",
        "She was first in line, second in her class, and third in the race.",
        "He finished first, she finished second, and I finished third.",
        "The first item is late, the second item is lost, and the third item is broken.",
        "Then I went to the store. Next, I called you. Finally, you answered.",
        "Let me know what time works: Monday at 3, Tuesday at 4, or Friday at 5.",
        "The score was 3 to 2, then 4 to 2.",
        "Take 1 tablet in the morning, 2 at noon and 3 at night.",
        "We have one car, two bikes and three scooters.",
        "The new paragraph of the contract is unclear.",
        "Our point one item is price. Point two is speed.",
        "Step up to the plate. Step down slowly.",
        "You can end the list whenever you like.",
        "In a period of two weeks we lost 5 pounds.",
        "The heading is wrong. Please fix it.",
        "Next item is the budget.",
        "I said first come, first served.",
        "Wait a second. First I need my keys. Second thoughts are normal.",
        "First Street is closed. Second Street is open. Third Street is under construction.",
        "First Baptist is on Main. Second Baptist is on Oak.",
        "Please add a checkbox to the form and a bullet point to the slide.",
        "Number one priority is safety. Number two is speed.",
        "There are two options: we stay, or we go.",
        "The three reasons are cost, time, and people.",
        "I need three things: a car, a phone, and some luck.",
        "Supplies are low. Agenda items are due Friday, not Monday, and certainly not Tuesday.",
        "Quote the price of the roof, then quote the price of the door.",
        "He asked for a second opinion, a third opinion, and a fourth opinion.",
        "My first call is at 9, my second call is at 10, and my third call is at 11.",
        "Second, I agree with Sam. First, though, we should ask Ann.",
        "Look at figure one, figure two and figure three.",
        "Chapter one is short. Chapter two is long. Chapter three is lost.",
        "One, I forgot. My mistake.",
        "I love you to the moon and back.",
        "At one point I had two jobs and three roommates.",
        "First thing tomorrow, call Sam. Second shift starts at 3.",
        "Do one thing at a time. Two at most.",
        "The list: he hated it.",
        "Our next steps are clear, simple, and cheap.",
        "The team scored in the first, second, and third quarters.",
        "Sam came in first, Ann second, and Bob third.",
        "Give one to Sam, two to Ann and three to Bob.",
        "Send 1 to Sam, 2 to Ann and 3 to Bob.",
        "Dose is 1 tablet, then 2 tablets, then 3 tablets.",
        "Check the box on page 2. Check the box on page 3.",
        "Agenda: none.",
        "Please note: Monday is a holiday, Tuesday is a half day, and Wednesday is normal.",
        "Two things: I'm late, and I'm sorry.",
        "Next, we should talk. Then, we can eat.",
        "First, I called the bank. Then, I waited for 40 minutes. Finally, I gave up.",
        "The first step is easy. Then it gets hard. Finally it gets fun.",
        "I'd like to make a bullet list someday.",
        "We need a break. New paragraphs are fine.",
        "Bring the check, box up the leftovers, and go.",
        "The line break in the poem is odd.",
        "To do that, list, sort, and count the files.",
        "It happened at 1. Then at 2. Then at 3.",
        "I ran 5 miles, biked 10, and swam 1.",
        "Dinner is at 6, the show is at 8. That's the list.",
        "He said to quote the price. End quote marks look odd.",
        "Never mind that list. Let's eat, drink, and rest.",
        "My colon hurts. The comma is missing.",
        "Step one foot in here and you will regret it. Step two feet back.",
        "I have number one hits and number two pencils.",
        "Task one team member with this and task two others with that.",
        "Never quote me on that.",
        "Please scratch that off the list.",
        "I'm 30 minutes away.",
        "Hello.",
        "Send it to a_b@example.com, then open https://example.com/x?y=1&z=2 and call me.",
        "Wait for a period of time.",
        "Check the first and second options.",
        "Use a comma before the next word.",
        "First, think carefully.",
        "We need a new lineup.",
        "Type \"new line\" here.",
        "I have a list: some are old, some are new, and some are broken.",
        "A few things: the car is late, the food is cold, and the kids are tired.",
        "My reasons: cost.",
        "In the first place, I never said that. In the second place, neither did you.",
        "The first two items are done and the third is not.",
        "Turn to page one. Two of you should read. Three can listen.",
        "One day, two friends met three strangers.",
        "My number one goal is to rest. My number two goal is to eat.",
        "First and foremost, thank you. Second, dinner is on me.",
        "Take the second left, then the first right, and go 3 miles.",
        "To start, let's eat. Then let's talk. Finally, let's rest.",
        "She lives at 1 First Street, apartment 2.",
        "If we need 3 or 4, order 5.",
        "The first call, the second call, and the third call all failed.",
        "First Sam spoke. Second Ann spoke. Third Bob spoke.",
        "Lunch is at noon. Next, one more thing. Last, thank you.",
        "We talked about one thing. Two hours later, we stopped.",
        "The next one is mine, the next item is yours.",
        "Please end the call. Stop the list from growing.",
        "In the new section of town, rents are $2,000.",
        "New section managers start Monday.",
        "Section title insurance is expensive.",
        "We put a line break between the two, and a new paragraph after it.",
        "Sort the list: oldest first, newest last, and blanks removed.",
        "Check the list: names, dates, and totals must match.",
        "I opened a new line of credit.",
        "First, I want to thank Ann. Second, I want to thank Sam.",
        "I read the updates. They are good. First, thanks. Second, I'm sorry.",
        "I weigh 150 pounds and run 5 miles, then 6.",
        "The numbers are 1, 2, and 3.",
        "Call me at 1. If not, 2. Or 3.",
        "We have number one in stock, and number two is on order.",
        "Testing one two three.",
        "First, thanks for coming. Second, I'm sorry we are late.",
        "Point one five percent is low.",
        "Next steps are to call Ann, email Bob, and wait.",
        "The agenda: we talk, we eat, we leave.",
        "I told him two things, and then I left.",
        "Send the checklist to Ann, Bob, and Sam.",
        "Ann asked about step one, and Bob asked about step two.",
        "Today we ate eggs, bread, and rice. Tomorrow we fast.",
        "I'd like one coffee, two teas, and three waters.",
    ])
    func staysProse(_ said: String) { #expect(format(said) == said) }

    @Test("An email gets a greeting, body and sign-off", arguments: [
        ("Hi Sam, thanks for the report. I'll review it tonight. Best, Anthony",
         "Hi Sam,\n\nThanks for the report. I'll review it tonight.\n\nBest,\nAnthony"),
        ("Hi Sam. Thanks for the report. Thanks, Sam.",
         "Hi Sam,\n\nThanks for the report. Thanks, Sam."),
        ("Good morning everyone, the meeting moved to 3:30. Thank you, Anthony Lovelace.",
         "Good morning everyone,\n\nThe meeting moved to 3:30.\n\nThank you,\nAnthony Lovelace"),
        ("Dear Dr. Lee, please find the report attached. Number one, sign page 2. Number two, send it back by June 1. Kind regards, Anthony",
         "Dear Dr. Lee,\n\nPlease find the report attached.\n1. Sign page 2\n2. Send it back by June 1\n\nKind regards,\nAnthony"),
        ("Hello Sam and Ann, the van is booked. New paragraph. Please bring 2 bags. Thanks, Anthony.",
         "Hello Sam and Ann,\n\nThe van is booked.\n\nPlease bring 2 bags.\n\nThanks,\nAnthony"),
        ("Hey, can you send the file?",
         "Hey, can you send the file?"),
        ("Hi Sam, new line thanks for the file.",
         "Hi Sam,\nthanks for the file."),
    ])
    func emails(_ said: String, _ expected: String) { #expect(format(said, isEmail: true) == expected) }

    @Test("A one-line field gets one line", arguments: [
        ("Shopping list: apples, pears and milk.",
         "Shopping list: apples, pears and milk."),
        ("Bullet point buy milk. Bullet point call Sam.",
         "Buy milk; Call Sam"),
        ("Hello new line thanks",
         "Hello thanks"),
        ("Heading: Budget. New line. First, buy milk. Second, buy eggs.",
         "Heading: Budget. First, buy milk. Second, buy eggs."),
        ("number one apples number two pears",
         "number one apples number two pears"),
    ])
    func singleLine(_ said: String, _ expected: String) { #expect(format(said, to: .singleLine) == expected) }

    @Test("Markdown editors get Markdown headings", arguments: [
        ("Heading: Budget. We are over by 10%.",
         "## Budget\n\nWe are over by 10%."),
    ])
    func markdown(_ said: String, _ expected: String) { #expect(format(said, to: .markdown) == expected) }

    @Test("With smart formatting off, only line breaks, bullets and checkboxes apply")
    func explicitCuesOnly() {
        for (said, expected) in [
            ("Bullet point buy milk. Bullet point call Sam.", "- Buy milk\n- Call Sam"),
            ("First point. New line. Second point. New paragraph. Final thoughts go here.", "First point.\nSecond point.\n\nFinal thoughts go here."),
            ("Shopping list: apples, pears and milk.", "Shopping list: apples, pears and milk."),
            ("First, call Sam. Second, email Bob.", "First, call Sam. Second, email Bob."),
            ("a new lineup of products", "a new lineup of products"),
        ] {
            #expect(TextPipeline.formattedPass(said, vocab: [], smart: false).text == expected)
        }
    }

    @Test("Saved snippets stay whole and can be list items")
    func snippets() {
        let snippet = SnippetEntry(trigger: "insert example", expansion: "New line. Do not change.")
        let said = TextPipeline.shieldSnippets("Bullet point buy milk. Bullet point insert example", snippets: [snippet])
        let result = TextPipeline.formattedPass(said.text, vocab: [], smart: true)
        #expect(result.structured)
        #expect(TextPipeline.restoreSnippets(result.text, tokens: said.tokens) == "- Buy milk\n- New line. Do not change.")
    }

    @Test("Destination follows the field and the app")
    func destinations() {
        #expect(FormattingDestination(nil) == .plain)
        #expect(FormattingDestination(FieldContext(bundleID: "com.tinyspeck.slackmacgap")) == .plain)
        #expect(FormattingDestination(FieldContext(bundleID: "md.obsidian")) == .markdown)
        #expect(FormattingDestination(FieldContext(bundleID: "md.obsidian", isSingleLine: true)) == .singleLine)
    }

    // MARK: Cleanup of text that already has layout

    @Test("Cleanup that keeps the layout is used", arguments: [
        ("- um buy milk\n- Call Sam", "- Buy milk\n- Call Sam"),
        ("1. um the projector\n2. The the cables", "1. The projector\n2. The cables"),
        ("1. Take 5 mg\n2. Take ten mg", "1. Take 5 mg\n2. Take 10 mg"),
        ("we need\n- uh 2 boxes\n- 1 van\n\nlet me know", "We need:\n- 2 boxes\n- 1 van\n\nLet me know."),
        ("- Fruit\n  - um apples", "- Fruit\n  - Apples"),
        ("so um we met. we agreed.\n\nthen we left", "So we met.\n\nWe agreed.\n\nThen we left."),
    ])
    func layoutKept(_ local: String, _ cleaned: String) {
        let result = TextPipeline.evaluatePolish(source: local, candidate: cleaned, structured: true)
        #expect(!result.triggered)
        #expect(result.safeText == cleaned)
    }

    @Test("Cleanup that changes the layout or a value is not used", arguments: [
        ("- Buy milk\n- Call Sam", "Buy milk and call Sam."),
        ("- Buy milk\n- Call Sam", "- Buy milk and call Sam"),
        ("- Buy milk\n- Call Sam", "- Buy milk\n- Call Sam\n- Rest"),
        ("- Buy milk\n- Call Sam", "1. Buy milk\n2. Call Sam"),
        ("- [ ] Buy milk\n- [ ] Call Sam", "- [x] Buy milk\n- [ ] Call Sam"),
        ("- Fruit\n  - Apples", "- Fruit\n- Apples"),
        ("- Milk\n- Eggs\n\nSee you at 5.", "- Milk\n- Eggs. See you at 5."),
        ("Hello.\n\nThanks.", "Hello. Thanks."),
        ("1. Take 5 mg\n2. Take 10 mg", "1. Take 10 mg\n2. Take 5 mg"),
        ("1. Take 5 mg\n2. Take 10 mg", "1. Take 5 mg\n2. Take 10"),
        ("- 1 van\n- 2 boxes", "- Van\n- 2 boxes"),
    ])
    func layoutChanged(_ local: String, _ cleaned: String) {
        let result = TextPipeline.evaluatePolish(source: local, candidate: cleaned, structured: true)
        #expect(result.triggered)
        #expect(result.safeText == local)
    }

    @Test("Cleanup may not turn plain prose into a list")
    func inventedLists() {
        let said = "we need milk eggs and bread from the store tonight", list = "We need from the store tonight:\n- Milk\n- Eggs\n- Bread"
        #expect(TextPipeline.evaluatePolish(source: said, candidate: list, structured: false, mayAddLists: false).reason == "invented_list")
        #expect(!TextPipeline.evaluatePolish(source: said, candidate: list, structured: false).triggered, "A style the user wrote may ask for lists.")
        #expect(!TextPipeline.evaluatePolish(source: "first call Bob second email Sue", candidate: "1. Call Bob\n2. Email Sue",
                                             structured: false, mayAddLists: false).triggered)
    }

    @Test("Finished layout skips cleanup only when its words are clean")
    func skipsCleanLayout() {
        let email = ToneProfile.builtInDefaults.first { $0.id == "email" }
        #expect(TextPipeline.shouldSkipPolish("- Buy milk\n- Call Sam", tone: nil, structured: true) == "structured_formatting")
        #expect(TextPipeline.shouldSkipPolish("- um buy milk\n- Call Sam", tone: nil, structured: true) == nil)
        #expect(TextPipeline.shouldSkipPolish("so um here is where we are\n\nit is late", tone: nil, structured: true) == nil)
        #expect(TextPipeline.shouldSkipPolish("- Buy milk\n- Call Sam", tone: email, structured: true) == nil)
    }

    // MARK: Through the coordinator

    private func dictate(_ said: String, cleaned: String, context: FieldContext? = nil,
                         profile: WritingProfile = .init()) async throws -> (HistoryItem, cleanupRequests: Int) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pf-layout-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try FlowDatabase(rootDirectory: root)
        try db.setWritingProfile(profile)
        let audio = root.appendingPathComponent("capture.wav")
        try testWAV(seconds: 2).write(to: audio)
        let transport = ScriptedTransport { request in
            let reply: [String: Any] = request.url?.host() == "api.anthropic.com"
                ? ["content": [["type": "text", "text": cleaned]], "stop_reason": "end_turn", "model": "test"]
                : ["text": said]
            return HTTPResponse(statusCode: 200, data: try JSONSerialization.data(withJSONObject: reply))
        }
        let vault = KeychainVault(backend: FlakyKeychain(CloudConfig(openAIKey: "o", anthropicKey: "a", groqTurboEnabled: false)), accessGroup: nil)
        let result = try await DictationCoordinator(database: db, vault: vault, transport: transport)
            .processRecording(audioURL: audio, source: .macDictation, durationMS: 2000, context: context)
        return (result.item, transport.bodies(host: "api.anthropic.com").count)
    }

    @Test("A list with filler words is cleaned and keeps its layout")
    func cleansStructuredText() async throws {
        let said = "Bullet point um buy 2 cartons of milk. Bullet point call Sam."
        let (kept, requests) = try await dictate(said, cleaned: "- Buy 2 cartons of milk\n- Call Sam")
        #expect(requests == 1)
        #expect(kept.deliveredText == "- Buy 2 cartons of milk\n- Call Sam")
        let (local, _) = try await dictate(said, cleaned: "Buy 2 cartons of milk and call Sam.")
        #expect(local.deliveredText == "- Um buy 2 cartons of milk\n- Call Sam")
        #expect(local.polishSkippedReason == "layout_changed")
    }

    @Test("A clean list needs no cleanup request, and Verbatim has no layout")
    func requestsAndVerbatim() async throws {
        let said = "Bullet point buy milk. Bullet point call Sam."
        let (clean, requests) = try await dictate(said, cleaned: "unused")
        #expect(requests == 0)
        #expect(clean.deliveredText == "- Buy milk\n- Call Sam")
        let (verbatim, _) = try await dictate(said, cleaned: "unused", profile: WritingProfile(strength: .verbatim))
        #expect(verbatim.deliveredText == said)
    }

    @Test("A one-line field never receives a line break")
    func oneLineDelivery() async throws {
        let (item, _) = try await dictate("so um first check the price and then uh second call them", cleaned: "1. Check the price\n2. Call them",
                                          context: FieldContext(isSingleLine: true))
        #expect(item.deliveredText == "1. Check the price; 2. Call them")
    }
}
