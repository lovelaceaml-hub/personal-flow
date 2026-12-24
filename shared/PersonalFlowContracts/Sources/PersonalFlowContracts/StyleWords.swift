import Foundation

/// The word tables `StyleMeaning` reads clauses with.
enum StyleWords {
    private static func set(_ words: String) -> Set<String> { Set(words.split(whereSeparator: \.isWhitespace).map(String.init)) }

    /// Phrases that say one thing, written as marks (`~not`) or as one plain word. The longest one wins.
    static let phrases = table(phraseList + "\n" + fromRewrites), lightPhrases = table(phraseList)

    private static func table(_ list: String) -> [String: [(parts: [String], marks: [String])]] {
        var table: [String: [(parts: [String], marks: [String])]] = [:]
        for line in list.split(separator: "\n") {
            let sides = line.components(separatedBy: " = ")
            guard sides.count == 2 else { continue }
            let marks = sides[1] == "." ? [] : sides[1].split(separator: " ").map(String.init)
            for phrase in sides[0].components(separatedBy: " | ") {
                let parts = phrase.split(separator: " ").map(String.init)
                table[parts[0], default: []].append((parts, marks))
            }
        }
        return table.mapValues { $0.sorted { $0.parts.count > $1.parts.count } }
    }

    /// Learned from rewrites, so only for the styles that rewrite.
    private static let fromRewrites = """
    but not sure | but not certain = but ~unsure
    bullet point this | bullet point that | bullet point these | bullet point the following | bullet this | bullet the following = list this
    the following = this
    if that is ok with you | if that is okay with you | if that ok with you | if that okay with you | if it is ok with you | if it is okay with you | if it ok with you | if it okay with you = ~polite
    i want to know | i would like to know | i just want to know = tell me
    give back = return
    gave back | given back = returned
    taken off | took off = removed
    """

    private static let phraseList = """
    not only | not just | not merely | not simply = ~notonly
    it should say that | it should say | it needs to say | it still needs to say | it should still say | it must still say | but still says | still says | still saying = ~says
    but also = also
    or not = .
    i get it = i understand
    in which case = then
    hold off on | hold off = delay
    in which = where
    i wanted to ask if you could | i wanted to ask whether you could | i wanted to ask if you can | i was going to ask if you could = can you
    either one | either option | either choice = either
    spell check | spellcheck = proofread
    may be best to | might be best to | may be better to | might be better to | may be wise to | might be wise to = ~may
    resubmitted | resent = submitted again
    resubmit | resend = submit again
    whether or not = whether
    if not = otherwise
    no doubt | without a doubt | without doubt = surely
    no matter = whatever
    not to mention = also
    not bad = good
    can not wait = excited
    can not wait to = excited
    no problem | no worries | not a problem | not a big deal | no big deal = sure
    do not worry | not to worry | no need to worry = noworry
    do not mind = fine
    if you do not mind | if that is ok | if that is okay | if that makes sense | if possible | if you can | if you could = ~polite
    not by much = slightly
    i apologize | i apologise | my apologies | i am sorry | i am so sorry | i am very sorry | i am really sorry | i regret = sorry
    i wanted to mention that | i wanted to mention | i just wanted to mention that | i wanted to let you know that | i wanted to say that | i wanted to say = .
    has kindly agreed to | have kindly agreed to | kindly agreed to | has agreed to | have agreed to = ~will
    i was wondering if you happen to know | i was wondering if you know | i am wondering if you know | do you happen to know | do you know | was wondering = tell me
    at all | after all | all right | all set to | first of all | above all | all in all = .
    all set = ready
    why do not we | why do not you | why not | how about we = ~should
    do not forget to | do not forget that | do not forget | never forget to | not forget to | not forget | remember to | please remember = ~remember
    remember = ~remember
    make sure to | make sure that | make sure | be sure to | ensure that | ensure | see to it that | see that = ~ensure
    no later than | not later than | at the latest by = by
    no more than | not more than | at most | up to | a maximum of | maximum = upto
    no less than | no fewer than | not less than | at least | a minimum of | minimum = atleast
    more than | over = over
    less than | fewer than = under
    not sure if | not sure whether | not sure that | not certain whether | not certain if | unsure whether | unsure if | uncertain whether | uncertain if = ~unsure ~whether
    not sure | not certain | unsure | uncertain | unclear | not clear | no idea | do not know | not know | have doubts = ~unsure
    do not think that | do not think | do not believe that | do not believe | do not feel like | doubt that | doubt = ~think ~not
    think that | think | guess that | guess | believe that | believe | suppose that | suppose | feel like | feel that | assume that | assume = ~think
    suspect that | suspect | reckon | in my opinion | in my view | to my mind | my understanding is that | my understanding is | as far as know | to my knowledge = ~think
    it seems that | it seems like | it seems | seems to | seem to | seems like | seems | seem | it appears that | it appears | appears to | appear to | appears | it looks like | looks like | apparently = ~think
    expect that | expect = ~think
    maybe | perhaps | possibly | potentially | conceivably | it is possible that | it is possible | there is a chance that | there is a chance | it may be that | it might be that | it could be that = ~may
    might | may = ~may
    probably | likely | most likely | very likely | presumably | in all likelihood | chances are | more than likely = ~likely
    unlikely | not likely = ~likely ~not
    could not = ~can ~not ~past
    could possibly | could maybe = ~may
    could = ~could
    can not | not able to | unable to | is unable to | are unable to | not possible to | impossible to | not in a position to = ~can ~not
    unable = ~can ~not
    can | able to | capable of = ~can
    happy to | glad to | available to | free to | in a position to = ~can
    got to | has got to | have got to | must | have to | has to | having to | need to | needs to | needed to | required to | obliged to | it is essential that | it is essential to | it is necessary to | it is important to | it is important that | essential to = ~must
    had to = ~must ~past
    should | ought to | supposed to | had better | would be best to | it would be best to | it would be wise to | it would be good to | it would be better to = ~should
    would suggest that | would suggest | would recommend that | would recommend | suggest that | suggest | recommend that | recommend | would advise = ~should
    about to | on the verge of = ~will
    will | shall | going to | agreed to | promise to | promise that | promise | guarantee that | guarantee | commit to | committed to = ~will
    used to | previously | formerly = ~formerly
    get used to | getting used to | am used to | is used to | are used to = accustomed
    go and | come and = .
    have been meaning to say that | have been meaning to say | have been meaning to tell you | been meaning to say = .
    thanks | thank you | many thanks | thank you so much | thanks so much = thanks
    wants to | want to | would like to | would love to | would like | would love | want | wants | hope to | hoping to | hope that | hope | hopefully | hoping | wish to | looking to | eager to | keen to = ~want
    try to | try and | trying to | tried to | attempt to | attempting to | attempted to | do my best to | do our best to | aim to | aiming to | work to = ~try
    planning to | plan to | plans to | planned to | intend to | intends to | intending to | plan on | planning on | thinking of | thinking about | considering | consider = ~plan
    would = ~would
    want you to | need you to | would like you to | want it to | need it to | would like it to | would you mind | do you mind | would appreciate it if you could | would appreciate it if you would | would appreciate it if you | would be great if you could | would be good if you could | would be helpful if you could | be grateful if you could | wondering if you could | wondering whether you could | wondering if you can | was hoping you could | like you to = ~ask
    please | kindly | go ahead and = ~please
    let us = ~letus
    unless | only if not = ~if ~not
    as long as | provided that | provided | on condition that | in the event that | in the event of | in case | assuming that | assuming | if = ~if
    whether = ~whether
    except for | except that | except | excluding | not including | other than | apart from | aside from | but not | with the exception of | everyone but = ~except
    instead of | rather than | as opposed to | in place of = ~except
    without = ~except
    never = ~never
    no one | nobody | nothing | none | neither | nowhere | nor = ~not
    no longer | not any longer | not anymore | not any more = ~not
    not yet | yet to = ~not
    figure out | work out | sort out = figure
    on your own | on my own | on our own | on their own | by yourself | by myself = alone
    as if | as though = asif
    not | no = ~not
    failed to | fail to | fails to | failing to | neglected to = ~not
    avoid | avoids | avoided | avoiding | refrain from | hold off on | hold off | holding off on | holding off | stay away from | keep from = ~not
    stop by | stop at | stopping by | stop in | stopped by = visit
    stop | stops | stopping | cease = ~not stop
    skip | skipping | leave out | omit | leaving out = ~not skip
    cancel | cancels | canceled | cancelled | cancelling | canceling | call off | called off | cancellation = ~not cancel
    hardly | barely | scarcely | hardly ever | rarely | seldom = ~rarely
    as soon as | once the | the moment = when the
    when | whenever = when
    look at | looking at | take a look at | have a look at | look over | go over | going over | look through | go through = review
    look into | looking into = investigate
    pick up | picking up | picked up = collect
    drop off | dropping off | dropped off = deliver
    set up | setting up = arrange
    get in touch with | reach out to | be in touch with | touch base with = contact
    follow up with | follow up on | follow up | following up = followup
    get back to = reply
    fill out | fill in | filled out | filled in = complete
    sign up for | sign up = register
    show up | turn up = come
    find out = check
    take care of | deal with | look after = handle
    get rid of | throw out | throw away = remove
    push back | put off = postpone
    run out of | ran out of | out of = lack
    right now | at the moment | at present | for now = now
    straight away | right away | asap | as soon as possible | at the earliest opportunity = immediately
    a lot of | lots of | a lot | plenty of = many
    a couple of | a couple = few
    a bit of | a little bit | a bit | a little = bit
    as well as = and
    as well = also
    in order to | so as to = to
    due to | because of | owing to | thanks to = because
    in addition | additionally | furthermore | moreover | plus = also
    by the way | at the end of the day | to be honest | to tell the truth | as you know | long story short | you know what mean | if you know what mean | or something | or whatever | and stuff | and so on = .
    sort of | kind of | you know | of course | and all that | what have you = .
    double booked = doublebooked
    set to = ~will
    to do list = todolist
    """

    /// Words of one group may stand in for each other. A word can be in more than one.
    static let groups: [String: Set<Int>] = {
        var table: [String: Set<Int>] = [:]
        for (number, line) in groupList.split(separator: "\n").enumerated() {
            for word in line.split(separator: " ") { table[root(String(word)), default: []].insert(number) }
        }
        return table
    }()

    private static let groupList = """
    call phone ring telephone dial
    say state mention
    tell inform notify say let advise mention
    ask request
    ask check inquire enquire wonder
    send forward email mail submit share pass
    send ship deliver dispatch
    get receive obtain arrive
    get buy purchase pick collect
    get bring fetch grab
    collect pick get
    come arrive here attend join
    come visit
    attend make join
    look review check examine inspect see read analyze
    check verify confirm
    check investigate find
    see watch view
    fix repair mend correct resolve sort
    broken busted damaged faulty break
    work function operate run
    begin start commence open
    finish complete done end wrap
    finish conclude
    close shut
    help assist support
    give provide supply hand
    give offer
    show display present
    explain describe clarify
    write draft compose prepare create
    create make build produce generate develop
    make do
    change edit modify alter update adjust
    change switch
    shorten trim condense
    summarize summary overview sum recap
    list bullet itemize
    translate translation
    compare comparison
    delete remove erase clear discard
    move shift relocate reschedule
    move transfer
    postpone delay reschedule
    late delay behind
    book reserve reservation schedule booking
    schedule arrange plan organize set
    plan propose
    meet meeting gather see
    meeting appointment session call
    talk speak chat discuss conversation discussion
    discuss review cover
    reply respond answer response
    question query
    pay cover settle
    paid settled
    cost price charge fee total
    owe due
    bill invoice
    refund reimburse
    money funds cash
    buy order
    use utilize
    need require want
    need necessary
    want like wish prefer
    like enjoy love
    keep maintain hold retain
    keep continue
    leave depart go
    leave stay
    put place set
    take bring carry
    remind reminder
    attend come
    contact reach
    chase follow
    push delay postpone
    set allow
    know aware understand
    think feel
    ready prepared set
    ready finished done complete
    big large huge
    small little tiny
    quick fast rapid brief quickly soon
    short brief concise
    hard difficult tough tricky
    easy simple
    good great fine excellent nice well
    bad poor terrible awful
    happy glad pleased delighted
    excited thrilled look forward
    angry upset annoyed
    tired exhausted
    kilo kg kilogram
    kilometre kilometer km
    gram g
    metre meter m
    litre liter l
    pound quid
    busy swamped
    sick ill unwell
    important crucial essential key critical
    problem issue trouble
    error mistake
    wrong incorrect mistaken
    right correct
    job task work
    kid child children
    people person guest attendee
    guy person people
    folk people everyone
    boss manager
    picture photo image
    car vehicle
    store shop
    house home
    doc document file
    paper document
    form paperwork
    stuff item material thing
    part component
    space room
    cold chilly freezing
    rain wet weather rainy
    loud noisy
    now currently immediately
    immediately soon
    today tonight
    evening tonight
    night nightly
    day daily
    week weekly
    month monthly
    year yearly annual annually
    before prior
    after once following
    after later
    again repeat
    also too additionally
    instead alternatively
    but however though
    because since reason
    about regarding concerning
    still remain yet
    already
    quiet silent
    stick jam
    wait hold
    miss lose
    lose lost
    forget remember
    allow let permit enable
    test try
    improve better
    many several numerous multiple
    few some couple several
    last previous
    another other additional extra more
    extra spare
    whole entire full
    second backup
    message text note
    note remark
    email mail
    message email
    client customer
    vendor supplier
    staff team employee
    doctor physician
    teacher instructor
    lunch meal
    food meal
    dinner supper
    party celebration
    trip travel journey
    speech talk
    idea suggestion proposal
    idea thought
    choose pick select
    decide decision
    agree agreement
    approve approval sign
    apply application
    register registration enroll enrol signup
    sorry apologize apologise apology apologies regret
    thank thanks grateful appreciate appreciated gratitude
    hello hi hey dear
    regards best sincerely cheers
    bye goodbye
    morning am
    problem difficulty
    happen occur
    result outcome
    include contain
    seat chair
    sofa couch
    print printed printout
    paint repaint
    drive driving
    ride lift
    walk stroll
    cook prepare
    clean tidy wash
    water irrigate
    stay remain
    live reside
    grow increase
    increase raise rise
    decrease reduce lower cut drop
    save store
    stop end
    noise sound
    phone cell mobile
    computer laptop
    website site page
    password passcode
    budget spending
    overspend overspending
    number figure
    amount quantity
    kind type sort
    way method manner approach
    place location venue spot
    area region
    step stage
    goal aim objective
    detail specific information info
    information data
    news update
    status progress
    condition state
    recommend suggest
    double twice
    pair two
    half
    nearby near close
    outside outdoors
    inside indoors
    upstairs
    downstairs
    bathroom restroom washroom
    grey gray
    metre meter
    centre center
    colour color
    trash garbage rubbish
    elevator lift
    apartment flat
    movie film
    soda drink beverage
    drink beverage
    maybe
    fall autumn
    holiday vacation
    mom mother mum
    dad father
    grandma grandmother
    grandpa grandfather
    unfortunately sadly
    basically essentially
    really very
    exactly precisely
    double-check recheck
    followup contact
    investigate explore
    handle manage
    responsible charge
    lead run manage
    host hold
    cover handle
    cover substitute
    swap exchange trade
    return back
    bring return
    sure certain happy
    proofread
    tighten shorten condense trim
    polish improve
    paraphrase reword rephrase rewrite
    simplify simple
    convert turn change transform
    add include insert
    suggest propose recommend suggestion
    find locate identify spot
    duplicate duplicated repeat
    guess estimate
    estimate quote
    overtime
    leak leaking drip
    quit resign left
    visit stop
    noworry worry
    fine okay ok
    drop deliver leave
    log record track
    copy duplicate
    attach enclose include
    draft version
    contract agreement
    deadline due
    """

    /// Pairs where one word must never stand for the other.
    static let opposites: [String: Set<String>] = {
        var table: [String: Set<String>] = [:]
        for line in oppositeList.split(separator: "\n") {
            let sides = line.components(separatedBy: " / ").map { $0.split(separator: " ").map { root(String($0)) } }
            guard sides.count == 2 else { continue }
            for a in sides[0] { for b in sides[1] where a != b { table[a, default: []].insert(b); table[b, default: []].insert(a) } }
        }
        return table
    }()

    private static let oppositeList = """
    increase raise rise grow higher high up / decrease reduce lower drop low fall down cut
    more extra additional / less fewer
    accept approve allow agree / reject deny refuse decline forbid disagree
    buy purchase / sell
    lend loan / borrow
    open start begin / close end finish shut
    early earlier sooner / late later
    arrive come / leave go depart
    win / lose
    send give / receive get
    include add / exclude remove delete
    first / last
    before / after
    push / pull
    left / right
    hot warm / cold cool
    big large long / small little short
    old / new
    true / false
    safe / dangerous
    pass / fail
    above over / below under
    north / south
    east / west
    inside / outside
    hire / fire
    import upload / export download
    happy glad / sad upset sorry
    on / off
    good great / bad poor
    fast quick / slow
    cheap cheaper / expensive dearer
    better best / worse worst
    easy / hard difficult
    morning / evening night afternoon
    internal / external
    public / private
    full / empty
    lock / unlock
    deposit / withdraw
    credit / debit
    same / different
    many most / few
    upstairs / downstairs
    keep / discard delete remove
    maximum / minimum
    """

    static let verbs = Set("""
    accept add adjust advise agree allow answer apologize apply approve arrange ask attach attend bake be begin book borrow break bring build buy
    calculate call carry change charge check choose clean clear close collect come compare complete compose compute confirm contact continue convert cook copy correct
    cover create cut decide decline delete deliver deny describe design develop discuss display do download draft drive drop edit email enter erase
    estimate examine exchange explain export extend feed fetch figure file fill find finish fix follow forward generate get give go grab grow
    handle help hire hold identify ignore import include increase inform inspect install invite invoice join keep know lead learn leave lend let list listen load lock
    look lower mail make manage mark measure meet mention merge message move notice notify offer open order organize pack paint park pass pay phone pick place
    plan play post postpone prepare present print proofread propose provide pull purchase push put raise read rearrange reboot receive recommend record reduce refund register reject relocate
    remind remove rename rent repair repeat replace reply report request reschedule research reserve reset resolve respond restart return review revise rewrite ring run save say
    schedule search see select sell send serve set share ship shorten show sign simplify sort speak spend start stay store submit suggest summarize support switch
    take talk tell test text thank throw tidy track train transfer translate try turn type update upload use verify visit wait walk wash watch water work wrap write
    investigate followup arrive depart happen owe cost rain break need want like love hate think feel miss lose win teach reach act pretend reveal reword rephrase analyze analyse
    prefer appear apologise replied deserve expect afford admit announce argue assume behave belong blame bother breathe celebrate chat climb collapse combine complain
    concentrate connect consider contain control count crash cry dance depend destroy differ disappear discover drown dry encourage enjoy escape examine exist expand explode
    fail fold forbid forgive freeze greet guess hesitate hope hurry hurt imagine insist invent invest iron join jump kick kiss knock laugh lift mix mow obey occur offer operate owe own
    paste perform persuade pray prevent promise protect prove punish quit recognize refuse regret rely remember rescue retire rush search seem separate shout sneeze solve spell spill
    struggle succeed suffer suppose surprise survive suspect sweep taste tear tempt tend threaten trust vanish vote warn waste welcome wish wonder worry
    polish tighten condense trim improve format reformat paraphrase capitalize punctuate transcribe
    stop skip cancel lack bite chase scan stick live die eat drink sleep wake wear hand hang pour plug unplug swap divide split combine group rank highlight outline brainstorm debug refactor
    """.split(whereSeparator: \.isWhitespace).map { root(String($0)) })

    /// Past forms that do not end in "ed", with the word they belong to.
    static let past: [String: String] = {
        var table: [String: String] = [:]
        for pair in pastList.split(whereSeparator: \.isWhitespace) {
            let sides = pair.split(separator: ":").map(String.init)
            table[sides[0]] = sides[1]
        }
        return table
    }()

    private static let pastList = """
    paid:pay sent:send got:get gotten:get went:go gone:go came:come took:take taken:take made:make left:leave gave:give given:give bought:buy brought:bring
    found:find saw:see seen:see met:meet kept:keep lost:lose won:win ran:run wrote:write written:write knew:know known:know told:tell said:say
    thought:think felt:feel held:hold heard:hear spoke:speak spoken:speak broke:break chose:choose chosen:choose drove:drive driven:drive ate:eat
    eaten:eat fell:fall fallen:fall forgot:forget forgotten:forget lent:lend sold:sell stood:stand taught:teach threw:throw thrown:throw understood:understand
    woke:wake wore:wear began:begin begun:begin built:build caught:catch drew:draw drawn:draw flew:fly grew:grow grown:grow hid:hide hidden:hide laid:lay led:lead
    meant:mean rang:ring rose:rise sang:sing sat:sit shook:shake showed:show shown:show slept:sleep spent:spend stuck:stick swam:swim wound:wind
    stole:steal stolen:steal bit:bite bitten:bite blew:blow froze:freeze frozen:freeze dealt:deal dug:dig fought:fight fed:feed hung:hang bent:bend
    done:do became:become overspent:overspend
    """

    /// Said in passing. A rewrite may leave these out or put them in without changing what is claimed.
    static let light = set("""
    basically thing things just actually really very quite pretty honestly literally simply so then also too still already even anyway well okay ok
    stuff quick quickly kindly currently now here there today's bit little sure surely certainly definitely sorry thanks hello bye regards best dear
    however therefore thus otherwise additionally meanwhile finally lastly next first second third additional regarding concerning about around
    order way case point fact time sort kind lot etc like know see mean go get come let make do have be take put look
    one ones someone anyone it that this these those which who whom whose what where why how such same other another else
    because since while although though whereas until till before after during by via per within between among toward towards into onto upon
    over under above below through across against along up down out off back away again together apart
    either any some many much own rather
    hi hey yeah yes yep nope oh um uh er hmm wow alright great good nice fine happy glad please kindly folks guys
    noworry worry noproblem including includes include included contain regards sincerely cheers attention note
    exactly precisely specifically particular particularly especially generally goal task context background
    constraints requirements details output format limits question questions request reminder reminders notes note summary update
    """)

    /// One of these may be new in a clause that keeps everything it had: "aren't here" and "have not arrived", "long" after "8 lines".
    static let carriers = Set("arrive receive tell inform prepare provide ask come attend outside long beforehand approximately part asif".split(separator: " ").map { root(String($0)) })

    /// A rough root, so "calls", "calling" and "called" are one word.
    static func root(_ word: String) -> String {
        if let base = past[word] { return root(base) }
        var word = word
        // "Summarise" and "summarize".
        if word.count > 6, let place = word.range(of: #"is(?=e$|ed$|es$|ing$|ation$)"#, options: .regularExpression) { word.replaceSubrange(place, with: "iz") }
        if ["reply", "apply", "supply", "family", "only", "early", "daily", "july", "rely", "ally"].contains(word) { return word }
        for ending in ["ations", "ation", "ions", "ion", "ings", "ing", "ied", "ies", "ed", "es", "ly", "s"] where word.count - ending.count >= 3 && word.hasSuffix(ending) {
            if ending == "s", word.hasSuffix("ss") || word.hasSuffix("us") { break }
            word = String(word.dropLast(ending.count))
            if ending == "ied" || ending == "ies" { word += "y" }
            break
        }
        if word.count > 3, let last = word.last, word.dropLast().last == last, !"ls".contains(last) { word.removeLast() }
        if word.count > 3, word.last == "e" { word.removeLast() }
        return word
    }
}
