import Foundation

enum MockEpisodeProvider {
    static let sample = Episode(
        id: UUID(),
        title: "Choose a podcast",
        audioURL: URL(fileURLWithPath: "/"),
        prompts: []
    )

    /// A ready-to-play episode from The Agora LA's own podcast, "Inside The Agora LA".
    /// Its questions were prepared ahead of time, so listeners can try check-ins
    /// before connecting an AI account. The audio streams from the podcast's public feed.
    static let sampleEpisodeID = UUID(uuidString: "5A3F2E10-7B4C-4D8E-9F60-1C2B3A4D5E6F")!

    static let sampleEpisode = Episode(
        id: sampleEpisodeID,
        title: "How Do We Stay Mentally Well in the Age of Technology? | LMFT Julie Frumin",
        audioURL: URL(string: "https://anchor.fm/s/105a11d68/podcast/play/103587325/https%3A%2F%2Fd3ctxlq1ktw2nl.cloudfront.net%2Fstaging%2F2025-5-3%2Fc484c712-0552-7c09-37ba-fafc58cdb4fb.mp3")!,
        sourceURL: URL(string: "https://open.spotify.com/episode/6cgOTIoE7u1oMRKxjnUWFR"),
        prompts: [
            Prompt(
                id: UUID(uuidString: "6E1B5A0C-3F2D-4C1E-9A11-0B6F1C2D3E01")!,
                timestampSeconds: 287.26,
                question: "Julie says healthy living today is like swimming upstream. What does she mean, and what examples does she give?",
                expectedAnswer: "Healthy habits used to be built into ordinary life, but now they take deliberate effort against modern culture. People used to eat real food instead of processed snacks like Cheetos, which she says are not food. People moved because their lives demanded movement instead of going to gyms. The same is true for connection: people now sit in dining halls without talking to each other.",
                timingVerified: true
            ),
            Prompt(
                id: UUID(uuidString: "6E1B5A0C-3F2D-4C1E-9A11-0B6F1C2D3E02")!,
                timestampSeconds: 367.82,
                question: "What did the CDC data Julie showed reveal about 10- to 14-year-old girls, and why does she point to the year 2012?",
                expectedAnswer: "Completed suicides, self-poisonings that sent girls to the emergency room, major depressive episodes and depressive symptoms all began rising in 2012. That was the year most teenagers were using social media daily and most Americans had a smartphone. She used pre-pandemic data from 2001 to 2018 so nobody could blame the pandemic for the youth mental health crisis.",
                timingVerified: true
            ),
            Prompt(
                id: UUID(uuidString: "6E1B5A0C-3F2D-4C1E-9A11-0B6F1C2D3E03")!,
                timestampSeconds: 585.66,
                question: "What did Julie's people-pleasing client use ChatGPT for, and why did she approve?",
                expectedAnswer: "His parents' friends wanted him to come camping during a weekend he had set aside to rest with his fiancee. He struggles to say no, had no excuse, and would not contact his therapist between sessions, so he asked ChatGPT to write a good excuse, and it did. She approved because he used AI as a tool, like a Swiss army knife, rather than as the lenses we see the world through or a constant companion.",
                timingVerified: true
            ),
            Prompt(
                id: UUID(uuidString: "6E1B5A0C-3F2D-4C1E-9A11-0B6F1C2D3E04")!,
                timestampSeconds: 741.90,
                question: "Julie names four main ways phones have changed our lives. What are they?",
                expectedAnswer: "We spend less time with each other face to face, we sleep less, we have access to everything, which brings endless news and comparison, and we have less capacity for focus and attention, so we read fewer books than ever.",
                timingVerified: true
            ),
            Prompt(
                id: UUID(uuidString: "6E1B5A0C-3F2D-4C1E-9A11-0B6F1C2D3E05")!,
                timestampSeconds: 871.42,
                question: "What are the three forms of connection Julie describes, and what does connection to yourself involve?",
                expectedAnswer: "Connection to ourselves, connection of mind to body, and connection to other people. Connection to yourself means hearing your own voice: finding stillness instead of taking in content all day, and taking moments to ask whether you are living in line with your values and what matters to you long term. Mind-body connection means listening when the body whispers before it screams.",
                timingVerified: true
            ),
            Prompt(
                id: UUID(uuidString: "6E1B5A0C-3F2D-4C1E-9A11-0B6F1C2D3E06")!,
                timestampSeconds: 984.06,
                question: "What does research show happens when people have their devices out in a social setting?",
                expectedAnswer: "It lessens the intimacy of the moment and people's overall enjoyment. Being present can make even a mundane moment feel elevated, but if everyone is perpetually elsewhere, a phrase she credits to MIT professor Sherry Turkle, it is no fun, like waiting in line for a roller coaster while looking at someone else's five-star dinner.",
                timingVerified: true
            ),
            Prompt(
                id: UUID(uuidString: "6E1B5A0C-3F2D-4C1E-9A11-0B6F1C2D3E07")!,
                timestampSeconds: 1131.90,
                question: "What are Julie's two tips for staying mentally well with technology, and why does being present need practice?",
                expectedAnswer: "First, be mindful of how you spend your time: check your usage, take a day off or cut back by about ten percent, and use technology intentionally so it works for you and not the other way around. Second, practice being present, for example by taking out an earbud, meditating or walking without your phone. If you never practice it, your brain cannot be present when it really matters, such as hearing the person in front of you.",
                timingVerified: true
            )
        ],
        feedURL: URL(string: "https://anchor.fm/s/105a11d68/podcast/rss"),
        episodeGUID: "df8152ed-161e-40aa-886f-5d3fe08e1ff6",
        transcript: sampleTranscript,
        summary: "Licensed marriage and family therapist Julie Frumin explains how phones and social media are reshaping mental health, from the sharp rise in depression, self-harm and suicide among 10- to 14-year-old girls since 2012 to adults who are perpetually elsewhere. She describes four main changes (less face-to-face time, less sleep, access to everything and weaker focus), argues that healthy living now means swimming upstream, and offers a way back through three kinds of connection: to yourself, between mind and body, and with other people. Her two tips are to be mindful of how you spend your time and to practice being present.",
        durationSeconds: 1147,
        artworkURL: URL(string: "https://d3t3ozftmdmh3i.cloudfront.net/staging/podcast_uploaded_episode/43794122/43794122-1748970244583-517b6fbe217aa.jpg")
    )

    private static let sampleTranscript = #"""
[[AUDIO_SECONDS 0.44-7.06]] Around 450 BCE, in ancient Athens, Greece, there was a place called the Agora, meaning
[[AUDIO_SECONDS 7.06-11.24]] gathering place, where thinkers came together to discuss the latest ideas.
[[AUDIO_SECONDS 11.82-14.18]] It was one of the greatest successes for humanity.
[[AUDIO_SECONDS 14.70-19.48]] The concept of democracy, the Pythagorean theorem, and the Hippocratic Oath were all
[[AUDIO_SECONDS 19.48-22.46]] born out of the city's greatest minds converging at once.
[[AUDIO_SECONDS 23.32-28.26]] The Agora is finally making an appearance once again, but this time armed with 21st century
[[AUDIO_SECONDS 28.26-28.62]] thought.
[[AUDIO_SECONDS 29.22-35.46]] In this podcast, you'll hear unfiltered keynote talks from world-class thinkers, scholars,
[[AUDIO_SECONDS 35.84-41.98]] and visionaries who join us live to explore life's biggest questions, from philosophy and
[[AUDIO_SECONDS 41.98-45.10]] science, to art, faith, and the future of humanity.
[[AUDIO_SECONDS 45.82-47.32]] Welcome to the Agora LA.
[[AUDIO_SECONDS 48.24-53.84]] We're going to also hear from Julie Frumin, who works as a family therapist, and is going
[[AUDIO_SECONDS 53.84-58.44]] to deal with the other side, too, how it impacts human relationships and how we find
[[AUDIO_SECONDS 58.44-61.68]] satisfaction even in the midst of technology.
[[AUDIO_SECONDS 61.68-63.32]] Hello, everyone.
[[AUDIO_SECONDS 63.32-65.06]] So my name is Julie Frumin.
[[AUDIO_SECONDS 65.06-67.06]] I'm a licensed marriage and family therapist.
[[AUDIO_SECONDS 67.06-72.20]] I'm in private practice in Westlake Village, and then I know Lindsay because I'm also the
[[AUDIO_SECONDS 72.20-76.00]] mental wellness expert at the Center for Health and Wellbeing at the Four Seasons Westlake Village.
[[AUDIO_SECONDS 76.00-77.42]] It's a real big mouthful.
[[AUDIO_SECONDS 77.42-82.62]] My talk today is about sustaining mental well-being in the age of technology.
[[AUDIO_SECONDS 82.62-89.20]] I started seeing teenagers in 2008, and then I've had two kids of my own since then.
[[AUDIO_SECONDS 89.20-90.04]] My son is 10.
[[AUDIO_SECONDS 90.04-91.24]] My daughter is 7.
[[AUDIO_SECONDS 91.24-97.62]] So over the course of doing this work in my private practice, I've seen a lot of young people.
[[AUDIO_SECONDS 97.62-101.70]] I've seen a lot of Gen Z. And then in the work that I do at the hotel, I've seen a lot
[[AUDIO_SECONDS 101.70-109.50]] of midlife people, so people like myself in their 40s and 50s navigating jobs, marriages, children, aging parents.
[[AUDIO_SECONDS 109.50-115.62]] And over the years, I've really come to notice as technology has become more and more pervasive
[[AUDIO_SECONDS 115.62-120.12]] in our lives that more of my conversations with my clients end up there.
[[AUDIO_SECONDS 120.12-125.34]] And so I end up asking, you know, teenagers, 20-somethings, "Hey, so, you know, I hear that
[[AUDIO_SECONDS 125.34-128.06]] you're lonely," or, "I hear that you're really struggling.
[[AUDIO_SECONDS 128.06-132.62]] You feel like you don't have much connection with people," or, "I feel like I hear that you
[[AUDIO_SECONDS 132.62-135.58]] are really self-critical.
[[AUDIO_SECONDS 135.58-139.02]] What, you know, can we talk a little bit about what you're doing during the day?"
[[AUDIO_SECONDS 139.02-146.62]] And oftentimes I hear, "Oh, you know, I'm spending this many hours in bed on my phone,"
[[AUDIO_SECONDS 146.62-149.24]] or, you know, "No, but it's not bad.
[[AUDIO_SECONDS 149.24-151.90]] It's what I like, and it's what I want to do."
[[AUDIO_SECONDS 151.90-156.24]] So, you know, that's interesting to think, "Okay, well, how am I, as a therapist, supposed
[[AUDIO_SECONDS 156.24-161.16]] to help somebody who is, you know, feeling really bad about themselves if they're spending
[[AUDIO_SECONDS 161.16-163.46]] six hours a day looking at beautiful people?
[[AUDIO_SECONDS 163.46-168.54]] Or how am I supposed to help somebody, perhaps more in my age bracket, improve their
[[AUDIO_SECONDS 168.54-173.26]] marriage or improve their relationship with their children if the entire time that they're
[[AUDIO_SECONDS 173.26-176.14]] home, they're on their laptop, iPad, and phone?"
[[AUDIO_SECONDS 176.14-178.76]] You know, so it makes it really difficult.
[[AUDIO_SECONDS 178.76-183.58]] And so, over the years, I've just noticed more and more that my conversations have become
[[AUDIO_SECONDS 183.58-191.18]] about how do we live in this world and stay human and stay connected and stay happy and, you know,
[[AUDIO_SECONDS 191.18-195.18]] not like, woo, bottles and, you know, bottles and boats happy, but like, you know, feeling
[[AUDIO_SECONDS 195.18-200.94]] like we have a sense of connection and then also meaning, you know, what, like, this meaning is really
[[AUDIO_SECONDS 200.94-202.30]] important, and then purpose as well.
[[AUDIO_SECONDS 202.30-203.30]] Like, what are we here for?
[[AUDIO_SECONDS 203.30-205.90]] What, what really matters when we put our heads down at night?
[[AUDIO_SECONDS 205.90-209.90]] Like, how do we, you know, how do we assess that we're doing in our, in our world?
[[AUDIO_SECONDS 209.90-215.02]] And so, over the last year, this is something new for me to do these talks about technology.
[[AUDIO_SECONDS 215.02-221.02]] I've been speaking publicly at the hotel for a long time about connection, especially post-COVID for
[[AUDIO_SECONDS 221.02-223.90]] corporate groups that come to the hotel for, for wellness weeks and stuff like that.
[[AUDIO_SECONDS 223.90-228.30]] I end up talking, doing some sort of like, you know, talk about mental health in the workplace
[[AUDIO_SECONDS 228.30-230.22]] or balance or burnout or something like that.
[[AUDIO_SECONDS 230.22-235.10]] But over the past year, as my son reached the age of 10 and his friends started getting
[[AUDIO_SECONDS 235.10-237.50]] smartphones, I was horrified.
[[AUDIO_SECONDS 237.50-243.50]] So, I decided to start talking to local parents about how we can collectively start to do this
[[AUDIO_SECONDS 243.50-247.90]] a little bit differently because not only is it showing up in my practice, but when I pulled
[[AUDIO_SECONDS 247.90-252.46]] back and looked at the research, the global research, it's a problem everywhere.
[[AUDIO_SECONDS 252.46-259.34]] So, as it turns out, in every area, healthy living is like swimming upstream.
[[AUDIO_SECONDS 259.34-264.62]] So, if you think about how do we eat, how do we eat today versus how we used to eat 100,
[[AUDIO_SECONDS 264.62-268.38]] 200, 300 years ago, or for all of eternity, forever, until now.
[[AUDIO_SECONDS 268.38-271.58]] Like, my daughter asked me that today, she's like, are these Cheetos expired?
[[AUDIO_SECONDS 271.58-272.54]] And I was like, it's not food.
[[AUDIO_SECONDS 272.54-273.66]] So, like, I don't know.
[[AUDIO_SECONDS 273.66-276.46]] Like, it's, you know, you're safe.
[[AUDIO_SECONDS 276.46-280.54]] You know, so then also too with exercise, you know, like we used to not have to go to these
[[AUDIO_SECONDS 280.54-282.62]] places and put on spandex and do this thing.
[[AUDIO_SECONDS 282.62-285.34]] Like, we just moved because our lives demanded movement.
[[AUDIO_SECONDS 285.34-287.26]] And the same is true for connection.
[[AUDIO_SECONDS 287.26-289.34]] We actually look around.
[[AUDIO_SECONDS 289.34-291.82]] People sitting in dining halls are quiet.
[[AUDIO_SECONDS 291.82-292.70]] They're not talking.
[[AUDIO_SECONDS 292.70-293.42]] You know?
[[AUDIO_SECONDS 293.42-298.70]] So, that's why this was so, so extremely important to me to start to bring about community events
[[AUDIO_SECONDS 298.70-300.62]] where we sit and talk to each other.
[[AUDIO_SECONDS 300.62-306.38]] And listening to somebody rant about something for 20 seconds is not the version of somebody
[[AUDIO_SECONDS 306.38-307.34]] that I want to ever hear.
[[AUDIO_SECONDS 307.34-308.54]] It doesn't invite empathy.
[[AUDIO_SECONDS 308.54-310.78]] It really divides.
[[AUDIO_SECONDS 310.78-315.26]] So, really, to live in a healthy way, we have to sort of like shake off a little bit of the
[[AUDIO_SECONDS 315.26-317.02]] modern day culture in all ways.
[[AUDIO_SECONDS 317.02-318.54]] And it's, you know, it's not easy.
[[AUDIO_SECONDS 319.82-321.66]] What we know now, and this is dark.
[[AUDIO_SECONDS 321.66-324.94]] This portion is a little bit dark, but necessary.
[[AUDIO_SECONDS 324.94-326.54]] This is what I wanted to show parents.
[[AUDIO_SECONDS 326.54-331.18]] So, if you look at this graph here, it goes from 2001 to pre-pandemic 2018.
[[AUDIO_SECONDS 331.18-334.38]] I wanted to make sure that we're doing pre-pandemic data so nobody could blame the
[[AUDIO_SECONDS 334.38-336.30]] pandemic on the mental health crisis of our youth.
[[AUDIO_SECONDS 337.02-342.54]] These four lines here are suicides, completed suicides, self-poisonings that sent people
[[AUDIO_SECONDS 342.54-347.34]] to the ER, major depressive episodes and depressive symptomology, beginning in the year 2012,
[[AUDIO_SECONDS 347.34-350.54]] which is the year that the majority of teenagers were using social media daily
[[AUDIO_SECONDS 350.54-353.58]] and the majority of Americans had a smartphone.
[[AUDIO_SECONDS 353.58-359.42]] So, it became necessary and almost like, you know, part of the way that teenagers lived.
[[AUDIO_SECONDS 359.42-364.22]] So, this is from 10 to 14-year-old girls, 10 to 14-year-old girls.
[[AUDIO_SECONDS 365.26-367.82]] So, it's from the CDC, just in case you're looking for it.
[[AUDIO_SECONDS 367.82-369.34]] People at first were like, this can't be true.
[[AUDIO_SECONDS 370.06-372.14]] It is, and it got worse during the pandemic.
[[AUDIO_SECONDS 372.14-377.66]] So, anything that's affecting our most vulnerable in this way, we have to look at not only for
[[AUDIO_SECONDS 377.66-380.78]] young people, but of course for young people and also for ourselves.
[[AUDIO_SECONDS 381.42-382.22]] Why is that?
[[AUDIO_SECONDS 382.22-383.18]] What is happening here?
[[AUDIO_SECONDS 384.38-385.26]] So, okay, hang on.
[[AUDIO_SECONDS 385.26-387.42]] I'm using technology to make this thing work here.
[[AUDIO_SECONDS 387.42-390.70]] So, the 2011 to 2019 stats, this is my last sort of dark moment.
[[AUDIO_SECONDS 391.34-394.86]] The ER admissions for self-harm tripled for 10 to 14-year-old girls.
[[AUDIO_SECONDS 394.86-398.86]] Suicide rate for 10 to 14-year-olds tripled, but for girls nearly quadrupled.
[[AUDIO_SECONDS 398.86-403.26]] And now, suicide is the second leading cause of death for 10 to 14-year-olds.
[[AUDIO_SECONDS 405.10-406.70]] What is happening?
[[AUDIO_SECONDS 406.70-408.46]] So, there's a lot, actually.
[[AUDIO_SECONDS 408.94-413.26]] And one of the things that I like to share is that we know that it's not something people
[[AUDIO_SECONDS 413.26-416.46]] will say, oh, it's school shootings or it's, you know, divisive American politics.
[[AUDIO_SECONDS 416.46-418.46]] Well, but this is also happening in Australia.
[[AUDIO_SECONDS 418.46-421.58]] It's also happening in the UK and Sweden and Switzerland.
[[AUDIO_SECONDS 421.58-424.46]] I mean, this is not an American phenomenon.
[[AUDIO_SECONDS 424.46-428.62]] This is something that's going on everywhere where we have had a drastic change to the way
[[AUDIO_SECONDS 428.62-432.06]] that childhood looks and actually the way that our lives look, too.
[[AUDIO_SECONDS 432.06-436.54]] I always like to talk about, people say, oh, you know, it's so good for babies to have a schedule.
[[AUDIO_SECONDS 436.54-437.50]] I'm like, well, it's good for adults.
[[AUDIO_SECONDS 437.50-438.78]] What's good for babies is good for adults.
[[AUDIO_SECONDS 438.78-442.94]] You know, oh, it's so good for babies to have, like, loving eye contact and skin-to-skin contact.
[[AUDIO_SECONDS 442.94-444.06]] Yeah, it's good for us, too.
[[AUDIO_SECONDS 444.06-446.22]] It's like, you know, so, yeah.
[[AUDIO_SECONDS 446.22-449.98]] So, anything that's affecting these people, these 10 to 14-year-olds and, you know, teenagers
[[AUDIO_SECONDS 449.98-453.98]] beyond and Gen Z broadly is also good for no matter what your age is.
[[AUDIO_SECONDS 453.98-455.66]] It's important to know.
[[AUDIO_SECONDS 455.66-460.30]] We have phones, in particular, have changed our lives in four main ways.
[[AUDIO_SECONDS 460.30-464.38]] We spend less time with each other face-to-face than ever across all age groups.
[[AUDIO_SECONDS 465.26-468.86]] We spend less time sleeping, so sleep is good.
[[AUDIO_SECONDS 468.86-471.18]] Sleep is really important for our mental health.
[[AUDIO_SECONDS 471.18-472.94]] It's like the cornerstone of mental health.
[[AUDIO_SECONDS 474.30-476.62]] We have access to everything.
[[AUDIO_SECONDS 476.62-479.98]] So, there are some good parts of this, and I actually have a really good AI story
[[AUDIO_SECONDS 479.98-482.06]] that when I got here tonight, I was like, ooh, I should share that one.
[[AUDIO_SECONDS 482.06-485.82]] So, I have this client, and I actually haven't seen him in a few years, but I saw him for
[[AUDIO_SECONDS 485.82-493.26]] a few years during his, like, sort of late 20s, working a big job for the first time, met
[[AUDIO_SECONDS 493.26-496.46]] the girl that he ended up getting engaged to, and he's a real people pleaser.
[[AUDIO_SECONDS 496.46-500.70]] So, if you know the people pleaser type, they can get taken advantage of, and they have some
[[AUDIO_SECONDS 500.70-504.22]] struggles, and they struggle to stand up for themselves and ask for what they want, you know?
[[AUDIO_SECONDS 504.78-510.54]] So, he's just a lovely, lovely person, and of course, would never bother me in between
[[AUDIO_SECONDS 510.54-513.26]] sessions to, like, ask for anything that he needs, right?
[[AUDIO_SECONDS 513.26-515.18]] Because that's the thing.
[[AUDIO_SECONDS 515.18-521.18]] So, he's engaged at this point, and he's like, you know, we'd had this conversation in our
[[AUDIO_SECONDS 521.18-525.42]] last session, and he'd said, I, you know, I'm just so grateful my fiance and I are going
[[AUDIO_SECONDS 525.42-527.42]] to take this weekend and just, like, hibernate.
[[AUDIO_SECONDS 527.42-531.98]] We've been so busy wedding planning, and, and I just, I'm just, you know, I don't have anything
[[AUDIO_SECONDS 531.98-534.94]] on the books, and I was like, that sounds, like, really what you need.
[[AUDIO_SECONDS 534.94-535.90]] That's going to be so great.
[[AUDIO_SECONDS 535.90-536.86]] I'll see you next week, you know?
[[AUDIO_SECONDS 536.86-541.66]] But in between, some friends of his parents, so, like, not his friends, like, people that
[[AUDIO_SECONDS 541.66-545.82]] he doesn't really know that well, contacted him, texted, and they were like, hey, we're
[[AUDIO_SECONDS 545.82-546.62]] driving through.
[[AUDIO_SECONDS 546.62-548.94]] We'd love to, like, come by, you know?
[[AUDIO_SECONDS 548.94-552.22]] We're actually on our way somewhat close to you to go camping.
[[AUDIO_SECONDS 552.22-556.54]] You guys should come, and he's like, oh, I don't want to do that.
[[AUDIO_SECONDS 556.54-557.58]] I don't want to do that, you know?
[[AUDIO_SECONDS 557.58-560.78]] Like, I really, but I don't have anything, I don't have an excuse.
[[AUDIO_SECONDS 560.78-562.06]] I don't have anything on the books.
[[AUDIO_SECONDS 562.06-563.42]] What am I supposed to do?
[[AUDIO_SECONDS 563.42-566.54]] And oh, gosh, he's not good at saying no, and he can't bother me.
[[AUDIO_SECONDS 566.54-567.98]] So what did he do?
[[AUDIO_SECONDS 567.98-569.42]] ChatGPT.
[[AUDIO_SECONDS 569.42-573.74]] He asked ChatGPT to come up with a good excuse for him, and it did.
[[AUDIO_SECONDS 573.74-575.42]] And I was like, that I approve of.
[[AUDIO_SECONDS 575.42-577.02]] I like that, you know?
[[AUDIO_SECONDS 577.02-581.10]] So yeah, let's use this stuff as the tool that it is, like the Swiss army knife, but not
[[AUDIO_SECONDS 581.10-582.62]] like the goggles, you know?
[[AUDIO_SECONDS 582.62-585.66]] Not like the lenses that we're seeing through, not the constant companion.
[[AUDIO_SECONDS 585.66-587.74]] Yeah, access to everything.
[[AUDIO_SECONDS 587.74-588.70]] So back to that.
[[AUDIO_SECONDS 588.70-588.94]] Yeah.
[[AUDIO_SECONDS 588.94-589.82]] So we do.
[[AUDIO_SECONDS 589.82-593.58]] I just question, like, how much do we really need to know?
[[AUDIO_SECONDS 593.58-595.90]] I used to listen, you know, around 2016.
[[AUDIO_SECONDS 595.90-596.62]] I think we all did.
[[AUDIO_SECONDS 596.62-598.54]] We all, like, upped our news content.
[[AUDIO_SECONDS 598.54-600.22]] It was not good for us as a whole.
[[AUDIO_SECONDS 600.22-605.58]] It was really, that's when I had a three-year-old and an infant.
[[AUDIO_SECONDS 605.58-613.26]] And so I was a little tired and listening with one earbud, you know, like walking around pissed
[[AUDIO_SECONDS 613.26-616.54]] off about everything, you know, about the world and politics and all that.
[[AUDIO_SECONDS 616.54-619.34]] And I just realized one day, I was like, I do not.
[[AUDIO_SECONDS 619.34-620.94]] I'm never going to run for office.
[[AUDIO_SECONDS 620.94-624.94]] I have done way too many things that have been caught on camera in my 20s, in your 30s.
[[AUDIO_SECONDS 624.94-626.14]] Like, I'm not running for office ever.
[[AUDIO_SECONDS 626.14-628.22]] So I don't have to know this.
[[AUDIO_SECONDS 628.22-630.06]] This is interesting.
[[AUDIO_SECONDS 630.06-630.94]] I don't need to know this.
[[AUDIO_SECONDS 630.94-631.82]] What do I need to know?
[[AUDIO_SECONDS 631.82-635.98]] What does it mean to know enough to feel like an informed, educated person?
[[AUDIO_SECONDS 635.98-637.02]] And what do I actually care about?
[[AUDIO_SECONDS 637.02-638.46]] Do I want to be impressive at a cocktail party?
[[AUDIO_SECONDS 638.46-639.34]] I mean, is that what it's about?
[[AUDIO_SECONDS 639.34-640.46]] Or like, what is this about?
[[AUDIO_SECONDS 640.46-640.86]] You know?
[[AUDIO_SECONDS 640.86-643.10]] So I was like, well, what if I just started putting it aside?
[[AUDIO_SECONDS 643.10-647.26]] What if I started by like doing a little less?
[[AUDIO_SECONDS 647.26-648.86]] So I quit Facebook.
[[AUDIO_SECONDS 648.86-650.54]] And then I was like, well, that felt really good.
[[AUDIO_SECONDS 650.54-650.94]] You know?
[[AUDIO_SECONDS 650.94-651.10]] Okay.
[[AUDIO_SECONDS 651.10-652.46]] Well, what if I did a little less than that?
[[AUDIO_SECONDS 652.46-653.82]] What if I quit Instagram?
[[AUDIO_SECONDS 653.82-655.10]] You know, because I was on both of the times.
[[AUDIO_SECONDS 655.10-656.54]] I was like, yeah, that sounds good.
[[AUDIO_SECONDS 656.54-656.78]] All right.
[[AUDIO_SECONDS 656.78-661.42]] What if I also stopped listening to this particular podcast of which I like the people,
[[AUDIO_SECONDS 661.42-662.70]] but really they're mad.
[[AUDIO_SECONDS 662.70-664.46]] So like, I'm listening to them be mad.
[[AUDIO_SECONDS 664.46-666.70]] So cut that out too, you know?
[[AUDIO_SECONDS 666.70-669.42]] So I'm going to just like, what if I just had like a little bit, you know?
[[AUDIO_SECONDS 669.42-672.94]] And what if I just started like spending, instead of spending that time doing those things,
[[AUDIO_SECONDS 672.94-677.82]] what if I made it a point to reach out to somebody like through the tool via text or
[[AUDIO_SECONDS 677.82-679.66]] phone to be like, hey, do you want to come over for coffee?
[[AUDIO_SECONDS 679.66-681.10]] I'm like, let's, let's talk.
[[AUDIO_SECONDS 681.10-682.14]] Or what do you want to take a walk?
[[AUDIO_SECONDS 682.14-683.10]] Would you take a walk?
[[AUDIO_SECONDS 683.10-684.22]] And what about that?
[[AUDIO_SECONDS 684.22-684.62]] You know?
[[AUDIO_SECONDS 684.62-688.38]] So access to everything is a very new phenomenon.
[[AUDIO_SECONDS 688.38-692.22]] We, even growing up for me, I, you know, I only knew the people I knew.
[[AUDIO_SECONDS 692.22-696.62]] And especially for teenagers, if you think about when you're forming your identity,
[[AUDIO_SECONDS 696.62-700.78]] the amount of comparison that I had access to was like Lindsay, Ashley, and Sarah,
[[AUDIO_SECONDS 700.78-702.46]] you know, like I grew up in rural Arkansas.
[[AUDIO_SECONDS 702.46-706.14]] So like literally, you know, there were not that many people to compare myself to.
[[AUDIO_SECONDS 706.14-712.14]] So now it's not natural to compare ourselves to the whole world because like our brains are
[[AUDIO_SECONDS 712.14-713.50]] natural comparison machines.
[[AUDIO_SECONDS 713.50-716.06]] It's not something that we can stop.
[[AUDIO_SECONDS 716.06-718.06]] It's not like, oh gosh, I hate that I do that.
[[AUDIO_SECONDS 718.06-720.38]] Like, no, like, I mean, just the way that you're wired.
[[AUDIO_SECONDS 720.38-721.18]] Like, it's okay.
[[AUDIO_SECONDS 721.18-723.90]] Our brains are trying to make sense of the world at all times.
[[AUDIO_SECONDS 723.90-729.34]] But the more you look at, the more somehow we find ourselves to be not doing enough and feeling
[[AUDIO_SECONDS 729.34-730.86]] not so good about ourselves.
[[AUDIO_SECONDS 730.86-735.02]] And then the last thing is that we have less capacity for focus and attention.
[[AUDIO_SECONDS 735.02-737.74]] And this one worries me as an avid book reader.
[[AUDIO_SECONDS 737.74-739.58]] We're like reading less books than ever.
[[AUDIO_SECONDS 741.10-741.90]] That's concerning.
[[AUDIO_SECONDS 741.90-743.98]] You know, something that takes a lot.
[[AUDIO_SECONDS 743.98-747.10]] Like we have a lot of problems in our world today that need solving.
[[AUDIO_SECONDS 747.10-752.54]] And how are we going to do it if we can't stay on task for long enough to do it?
[[AUDIO_SECONDS 752.54-757.34]] And what happens is that, you know, the more that you scroll in this infinite scroll format
[[AUDIO_SECONDS 757.34-761.42]] with 20 second clips, the more that your brain starts to anticipate 20 second clips.
[[AUDIO_SECONDS 761.66-764.46]] And so it makes it actually harder to sustain.
[[AUDIO_SECONDS 764.94-770.22]] So it's not just that you've got a vibrating beeping next to you, which of course is going
[[AUDIO_SECONDS 770.22-777.26]] to take your focus, but it's actually rewiring your brain with changing dopamine receptors.
[[AUDIO_SECONDS 777.26-781.82]] That's kind of like that's not the best thing, but I don't want to be totally doomsday here.
[[AUDIO_SECONDS 781.82-785.26]] But like we just need to be aware of that for our youngest people.
[[AUDIO_SECONDS 785.26-788.78]] We need to be really, really careful and conscientious and for ourselves as well.
[[AUDIO_SECONDS 788.78-792.30]] We just need to notice like when it's what's pulling us out of the moment.
[[AUDIO_SECONDS 792.30-796.62]] You know, like if you're out with people that you love, are you being pulled out?
[[AUDIO_SECONDS 796.62-800.38]] You know, and if so, by what and how do we make changes to that?
[[AUDIO_SECONDS 800.38-804.94]] So we've got to reconnect when I talk about connection at the hotel, I always talk about
[[AUDIO_SECONDS 804.94-810.46]] three different forms connection to ourselves, connection of mind to body, and then connection
[[AUDIO_SECONDS 810.46-811.18]] to other people.
[[AUDIO_SECONDS 811.18-814.46]] So I think the connection to other people is kind of self-explanatory, but I like to break
[[AUDIO_SECONDS 814.46-817.98]] up connection to self from the connection of our minds to bodies.
[[AUDIO_SECONDS 817.98-823.58]] So, you know, connection to self is really about hearing your own voice.
[[AUDIO_SECONDS 824.46-827.58]] We are being talked at, which I'm doing to you right now.
[[AUDIO_SECONDS 827.58-834.06]] But, you know, if we're not careful, we could listen to amazing, brilliant content all day
[[AUDIO_SECONDS 834.06-834.86]] long.
[[AUDIO_SECONDS 834.86-837.74]] There's so much out there to see.
[[AUDIO_SECONDS 837.74-841.18]] There's so many amazing things to read.
[[AUDIO_SECONDS 841.18-845.26]] And yet it's important at times to just have stillness.
[[AUDIO_SECONDS 845.26-847.10]] And that is swimming upstream.
[[AUDIO_SECONDS 847.10-852.62]] That takes swimming upstream to find, to find that stillness and to hear our own voice,
[[AUDIO_SECONDS 852.62-855.74]] to take moments to think, am I living in line with my values?
[[AUDIO_SECONDS 855.74-861.42]] And when it comes to mental well-being, we need to know, you know, we need to be on course
[[AUDIO_SECONDS 862.22-865.18]] with our own set of values and with what matters to us long-term.
[[AUDIO_SECONDS 866.14-870.06]] The connection of mind to body is obviously huge because if we don't listen when our bodies
[[AUDIO_SECONDS 870.06-871.42]] whisper, then they're going to scream.
[[AUDIO_SECONDS 872.30-877.18]] And it's really easy to be disconnected from what's going on to our bodies because we're so
[[AUDIO_SECONDS 877.18-880.22]] cerebral and we're so, again, we're distracted.
[[AUDIO_SECONDS 881.26-886.06]] But we really need to pause and sometimes just like remind ourselves to let go of everything that
[[AUDIO_SECONDS 886.06-892.38]] we're holding on to, just kind of shake it off and be more aware of how much we move throughout the
[[AUDIO_SECONDS 892.38-895.02]] day and be more aware of our breath, be more present.
[[AUDIO_SECONDS 895.02-897.02]] So those are the first two.
[[AUDIO_SECONDS 897.02-902.54]] And then, of course, connection, reconnection to other people and meaningful connection, too.
[[AUDIO_SECONDS 902.54-905.26]] Because what we know, and is this a duh moment?
[[AUDIO_SECONDS 905.26-909.74]] I mean, a lot of the things I say, it's like, yes, of course, it's like broccoli and peas or whatever.
[[AUDIO_SECONDS 909.74-911.58]] Like, yes, of course, we know this stuff.
[[AUDIO_SECONDS 911.58-919.26]] But it's stuff that we don't think about or maybe we don't prioritize or put on the calendar, necessarily,
[[AUDIO_SECONDS 919.26-921.66]] like breathe or talk to a friend.
[[AUDIO_SECONDS 922.38-927.18]] And if we don't, if we don't, then all of a sudden the day can be gone before we know it.
[[AUDIO_SECONDS 927.98-931.66]] So one of the things that we know, this is the duh moment thing I was about to say,
[[AUDIO_SECONDS 931.66-937.98]] the duh thing is research has shown that when people have their devices out in a social environment,
[[AUDIO_SECONDS 937.98-942.54]] it lessens the intimacy of that moment.
[[AUDIO_SECONDS 942.54-947.18]] And it lessens the people's perception of enjoyment as a whole.
[[AUDIO_SECONDS 947.18-953.26]] And so whether or not we are present and in the moment, even just doing something mundane,
[[AUDIO_SECONDS 953.26-955.42]] that can be elevated and amazing.
[[AUDIO_SECONDS 955.42-959.82]] But if we're all sort of like in separate spaces, if we're all perpetually elsewhere,
[[AUDIO_SECONDS 959.82-960.78]] I didn't come up with that.
[[AUDIO_SECONDS 960.78-962.86]] It was, you know, this MIT professor who said it.
[[AUDIO_SECONDS 962.86-963.82]] I can't remember her name right now.
[[AUDIO_SECONDS 963.82-964.94]] Sherry Turkle, I think.
[[AUDIO_SECONDS 964.94-966.86]] We are perpetually elsewhere.
[[AUDIO_SECONDS 966.86-968.62]] Then that's no fun.
[[AUDIO_SECONDS 968.62-972.94]] You know, if you're standing in line for like a roller coaster and you're like
[[AUDIO_SECONDS 972.94-976.38]] looking at somebody else who's dining at a, you know, five-star restaurant,
[[AUDIO_SECONDS 976.38-979.82]] are you at the amusement park or, you know, where are you?
[[AUDIO_SECONDS 979.82-981.18]] And are you having fun?
[[AUDIO_SECONDS 981.18-984.06]] You know, so we just have to be really cognizant of that.
[[AUDIO_SECONDS 984.86-987.10]] These are my two little tips for how to do it.
[[AUDIO_SECONDS 987.10-989.34]] You know, we've got to be mindful of how we spend our time.
[[AUDIO_SECONDS 989.34-991.74]] One of the first things you can do is check your usage.
[[AUDIO_SECONDS 991.74-994.14]] You know, just really like face the, face the music.
[[AUDIO_SECONDS 994.14-997.98]] You know, pull it out and just look at it and just move, you know, then make a change.
[[AUDIO_SECONDS 997.98-1001.02]] Some of the ways we can make a change or to maybe take a day off.
[[AUDIO_SECONDS 1001.02-1002.22]] Maybe if that's too much for you.
[[AUDIO_SECONDS 1002.22-1004.46]] Maybe imagine cutting it back by 10%.
[[AUDIO_SECONDS 1004.46-1009.18]] You know, there's a lot of different ways that we can sort of be intentional with how
[[AUDIO_SECONDS 1009.18-1011.74]] we utilize these amazing things.
[[AUDIO_SECONDS 1011.74-1013.26]] Again, I'm not anti.
[[AUDIO_SECONDS 1013.26-1019.34]] I love to order my coffee on my app or I like to FaceTime with my mom who's still in Arkansas.
[[AUDIO_SECONDS 1019.34-1022.06]] And it's like really meaningful to be able to do that.
[[AUDIO_SECONDS 1022.06-1024.30]] But we just need to be intentional.
[[AUDIO_SECONDS 1024.30-1027.90]] We need to be using it in the way that works for us and not the other way around.
[[AUDIO_SECONDS 1027.90-1030.30]] So we need to be mindful of how we spend our time.
[[AUDIO_SECONDS 1030.30-1033.26]] When it comes to kids, especially, one of the arguments I hear is they're like,
[[AUDIO_SECONDS 1033.26-1036.30]] well, you know, that data is, it's correlational.
[[AUDIO_SECONDS 1036.30-1039.10]] It's not causal where, you know, we don't have causal data.
[[AUDIO_SECONDS 1039.10-1040.78]] I'm like, okay, okay, that's true.
[[AUDIO_SECONDS 1040.78-1041.42]] That may be true.
[[AUDIO_SECONDS 1041.42-1044.38]] You know, so let's say that none of the mental health data exists.
[[AUDIO_SECONDS 1044.38-1045.98]] Let's say it doesn't exist.
[[AUDIO_SECONDS 1045.98-1047.98]] There is no mental health data.
[[AUDIO_SECONDS 1047.98-1052.06]] I am still concerned that children are spending an average, especially teens,
[[AUDIO_SECONDS 1052.06-1055.50]] an average of nine hours online per day, nine hours.
[[AUDIO_SECONDS 1055.50-1058.46]] They get an average of 275 notifications per day.
[[AUDIO_SECONDS 1058.46-1060.46]] They have their notifications turned on, by the way.
[[AUDIO_SECONDS 1060.46-1063.66]] So I am concerned because what else are they doing?
[[AUDIO_SECONDS 1063.66-1067.18]] Like we are supposed to, as humans, be doing things, be creating things,
[[AUDIO_SECONDS 1067.18-1070.86]] be talking to people and like exercising and working.
[[AUDIO_SECONDS 1070.86-1073.50]] And I don't know, there's just like a million, billion other things they could be doing.
[[AUDIO_SECONDS 1073.50-1077.42]] And if you're spending hours and hours and hours online, it's an opportunity cost problem.
[[AUDIO_SECONDS 1077.42-1080.54]] You know, so we've got to be mindful of what we're doing because again,
[[AUDIO_SECONDS 1080.54-1085.10]] I'm really hoping big things for, for, you know, improving the world from you people.
[[AUDIO_SECONDS 1086.06-1088.22]] You guys have big, you know, big things to do in this world.
[[AUDIO_SECONDS 1088.22-1090.62]] And then the second thing, the last thing is we have to practice it.
[[AUDIO_SECONDS 1090.62-1094.30]] We have to practice being present and you have to decide what that looks like for you.
[[AUDIO_SECONDS 1094.30-1095.42]] Is it taking out the earbud?
[[AUDIO_SECONDS 1095.42-1097.42]] Is it sitting and meditating?
[[AUDIO_SECONDS 1097.42-1099.42]] Is it walking without your phone?
[[AUDIO_SECONDS 1099.42-1101.02]] Um, what is that?
[[AUDIO_SECONDS 1101.02-1105.10]] But we have to, we can't do it when we need it, when we really need to call upon being
[[AUDIO_SECONDS 1105.10-1110.38]] present and like tapping in and, and, you know, hearing the person in front of us that matters,
[[AUDIO_SECONDS 1110.38-1111.02]] talk to us.
[[AUDIO_SECONDS 1111.02-1115.10]] We can't do it if we never ever practice it because our brains literally can't, can't handle it.
[[AUDIO_SECONDS 1115.10-1119.90]] So with that, I encourage you to take that and, you know, it's not, it's not doomsday,
[[AUDIO_SECONDS 1119.90-1121.26]] but it's awareness building.
[[AUDIO_SECONDS 1121.26-1127.18]] And so let's, let's all just start to, you know, really pay attention to, are we using it
[[AUDIO_SECONDS 1127.18-1130.30]] or is it using us and move forward in that direction?
[[AUDIO_SECONDS 1130.30-1131.90]] So thank you so much for your time.
[[AUDIO_SECONDS 1135.74-1138.22]] Thank you for listening to Inside the Agora.
[[AUDIO_SECONDS 1138.86-1141.26]] This podcast is currently unfunded.
[[AUDIO_SECONDS 1141.74-1147.58]] If you would like to support us, please visit www.agorala.org.
"""#
}
