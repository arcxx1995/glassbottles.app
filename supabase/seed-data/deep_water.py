# Deep Water cards (v3 C5). Source of truth for the deck; render with
#   python3 supabase/seed-data/deep_water.py sql   > (paste into the migration)
#   python3 supabase/seed-data/deep_water.py html  > review page
# Rules for every card: no names, places, ages, jobs, schools, looks or
# contact details asked for (anonymity); no trauma prompts (deep means
# reflective, not painful); answerable in a few lines; passing is always fine.
import html
import sys

SHALLOWS = [
    "What sound would you happily fall asleep to every night?",
    "What's a small thing that made today a little better?",
    "Tea, coffee, something else, or nothing at all?",
    "What's the coziest place you've ever sat?",
    "Which season do you feel most like yourself in?",
    "What's a food you could eat every week without getting tired of it?",
    "Rain on a window or snow outside: which one?",
    "What's something you own that's older than it looks?",
    "Do you prefer sunrises or sunsets, and why?",
    "What's a smell that takes you somewhere?",
    "What's the last thing that made you laugh out loud?",
    "If your day had a weather report, what would it say?",
    "What's a song you never skip?",
    "What do you like to have within arm's reach when you work?",
    "Socks on or off at home?",
    "What's a hobby you'd try if it cost nothing?",
    "What's your favourite way to spend a slow morning?",
    "Which animal do you think would be the best roommate?",
    "What's a word you just like the sound of?",
    "What's a snack you secretly think is underrated?",
    "If you could have one superpower only on Tuesdays, what would it be?",
    "What's the best thing about the room you're in right now?",
    "Window seat or aisle seat?",
    "What's a colour you're drawn to lately?",
    "What's something you're looking forward to this week, however small?",
    "Do you name your plants, your devices, or anything else?",
    "What's a game you were weirdly good at as a kid?",
    "Which do you trust more: a paper list or a phone reminder?",
    "What's a texture you love?",
    "If you had a boat, what would you call it?",
    "What's the best thing you've eaten this month?",
    "What's a place you like to walk without a destination?",
    "What's your ideal amount of noise when you're thinking?",
    "Night owl, early bird, or somewhere adrift in between?",
    "What's something you collect, even by accident?",
    "What's a book, show or film you've returned to more than once?",
    "What's a tiny luxury you allow yourself?",
    "If you could hear one instrument outside your window right now, which?",
    "What's the best present you've ever given?",
    "What would be on the menu at your imaginary café?",
    "What's a smell you dislike that others seem to love?",
    "What do you do with your hands when you're thinking?",
    "Stars or the moon?",
    "What's a fact you love telling people?",
    "What's the most comfortable thing you own?",
    "If you could live inside a painting for a day, what kind would it be?",
    "What's your favourite kind of weather to stay in?",
    "What's something simple you're good at making?",
    "Sweet or savoury breakfast?",
    "What's an app or tool you'd actually miss?",
    "What's a sea creature you feel a little kinship with?",
    "What's your favourite sound in a house at night?",
    "If you had to wear one colour forever, which?",
    "What's a habit of yours that a stranger would find charming?",
    "What's the last thing you learned just because you were curious?",
    "What's a small object that always makes you smile?",
    "Long walk or long bath?",
    "What's a nickname you'd give the moon?",
    "Which do you prefer: making plans or being invited?",
    "What's a smell from a kitchen that you love?",
    "What's a piece of music that feels like the sea?",
    "What do you like to do in the first ten minutes after you wake up?",
    "If you could pause the world for an hour, what would you do?",
    "What's the best bench, chair or step you know?",
    "What's something you've fixed yourself?",
    "Do you prefer a messy desk or a clear one?",
    "What's a candle scent or tea flavour you'd invent?",
    "Which do you like more: the journey or arriving?",
    "What's your favourite way to say goodnight to a day?",
    "What's something that's always in your bag or pockets?",
]

OPEN_WATER = [
    "What's something you changed your mind about in the last few years?",
    "What does a really good day look like for you, start to finish?",
    "What's a skill you're slowly getting better at?",
    "When do you feel most focused?",
    "What helps you when your thoughts get too loud?",
    "What's a kindness from a stranger you still remember?",
    "What's something you do differently from most people you know?",
    "What does rest actually look like for you?",
    "What's a rule you made for yourself that really works?",
    "What's something you're proud of that nobody really noticed?",
    "How do you know when you need a break?",
    "What's a place that feels like it was made for you?",
    "What's a question you love being asked?",
    "What's something you used to be scared of and now aren't?",
    "What does friendship mean to you right now?",
    "What makes a conversation feel easy for you?",
    "What's a project you started for fun that you'd love to finish?",
    "What's something about your daily routine you wouldn't change?",
    "When did you last surprise yourself?",
    "What's a compliment you've never forgotten?",
    "What do you wish more people understood about quiet people?",
    "What's something you're learning to let go of?",
    "Who taught you something important without meaning to?",
    "What's a small tradition you keep, just for yourself?",
    "What's your favourite way to help someone?",
    "What does home feel like, rather than look like?",
    "What's something you'd love to be able to explain well?",
    "What do you reach for on a hard day?",
    "What's a mistake that turned out well?",
    "What does a perfect evening alone look like?",
    "What makes you trust someone?",
    "What's something you love that you rarely talk about?",
    "What's an idea that changed how you see everyday things?",
    "How do you like to celebrate small wins?",
    "What's a goal you have that has nothing to do with work?",
    "What's something you appreciate more now than you used to?",
    "What would you put in a letter to yourself a year from now?",
    "What part of your day feels most like yours?",
    "What do you do when you can't sleep?",
    "What's a question you've been turning over lately?",
    "What kind of help is easiest for you to accept?",
    "What's something your younger self would be surprised you enjoy?",
    "When do you feel most like yourself around other people?",
    "What do you find beautiful that others might overlook?",
    "What's one thing that makes starting a task easier for you?",
    "What's a story you love telling about something that happened to you?",
    "What does a good apology sound like to you?",
    "What's something you're patient about, and something you aren't?",
    "What's a time you felt really understood?",
    "What do you hope people feel after spending time with you?",
    "What's a choice you made that you'd make again?",
    "What do you like about the way you think?",
    "What's something you'd teach a group of strangers for an hour?",
    "What's the best advice you've ignored, and why?",
    "Which do you value more: being understood or being left alone?",
    "What's something you do that recharges you?",
    "What's a small promise you keep to yourself?",
    "What's a way you've grown that you're quietly glad about?",
    "What does a good friendship feel like when you're apart?",
    "What do you wish you had more time for?",
    "What's something that always calms you down, almost instantly?",
    "What do you need from the people around you to do your best work?",
    "What's a habit you'd like to grow, gently?",
    "What's a moment this year you'd like to keep in a bottle?",
    "What makes a place feel safe to you?",
    "How do you make decisions when you can't decide?",
    "What's a strength of yours that took you a while to notice?",
    "What do you look for in a good evening with someone?",
    "What's something you're curious about right now?",
    "What would you like to get better at saying no to?",
]

DEEP = [
    "What do you hope stays the same about you, whatever changes?",
    "What's something you know now that you wish you'd known sooner?",
    "When do you feel most at peace?",
    "What does a meaningful life look like to you, in a sentence?",
    "What's a belief you hold that you've really tested?",
    "What would you do differently if nobody were watching or judging?",
    "What's something you're still learning to forgive yourself for, if you'd like to share?",
    "What does being brave look like in your everyday life?",
    "What's a question you'd ask your future self?",
    "Who are you when you're not trying to be anything?",
    "What's a hope you don't often say out loud?",
    "What has quiet given you that noise never did?",
    "What do you want to be remembered for by the people closest to you?",
    "What's something you're slowly making peace with?",
    "What makes you feel truly seen?",
    "What would a kinder version of your inner voice say to you today?",
    "What's a turning point that looked small at the time?",
    "What do you protect most in your life?",
    "What's something you'd like to stop apologising for?",
    "What does enough mean to you?",
    "What part of yourself took the longest to accept?",
    "What would you like more courage for?",
    "What does it feel like when you're at your best?",
    "What do you think you're here to notice?",
    "What's a door you closed that you're glad you did?",
    "What's something gentle you'd like to give yourself this year?",
    "When did you last feel completely free?",
    "What's a feeling you'd like to have more often?",
    "What do you wish someone had told you about being an adult?",
    "What does connection feel like to you, when it's real?",
    "What would you tell someone who feels like they don't fit in?",
    "What's a question you'd like to stop asking yourself?",
    "What do you want your days to add up to?",
    "What does love look like in small actions, for you?",
    "What are you most grateful for that you didn't choose?",
    "What's something about you that only shows over time?",
    "What does it mean to you to be a good friend to yourself?",
    "What's a fear that has shrunk as you've grown?",
    "What's something you'd keep if you had to start your life over?",
    "What kind of person do you want to be on your hardest days?",
    "What does your ideal quiet future look like?",
    "What's a truth about yourself you've only recently put into words?",
    "What has helped you most through change?",
    "What do you think makes a person feel at home with someone?",
    "What would you like to be more honest about?",
    "What gives you hope, even on grey days?",
    "What's a part of your story you'd like to tell differently one day?",
    "What do you most want to understand about other people?",
    "What does a slow, good life look like for you?",
    "What's something you know about yourself that surprised you?",
    "How do you want to feel when you look back on this year?",
    "What do you carry with you from the people who shaped you?",
    "What does it take for you to open up to someone?",
    "What is something you would like to begin again?",
    "What would make you feel lighter right now?",
    "What does belonging mean to you?",
    "What would you write in a bottle for a stranger who needs it?",
    "What's a small way you'd like to change the world around you?",
    "What do you think the sea would say about you?",
    "What are you quietly building, in your life or in yourself?",
]

LEVELS = [('shallows', 'Shallows', SHALLOWS), ('open', 'Open water', OPEN_WATER), ('deep', 'Deep', DEEP)]


def sql():
    rows = []
    for key, _, cards in LEVELS:
        for c in cards:
            rows.append("  ('%s', '%s')" % (key, c.replace("'", "''")))
    return "INSERT INTO public.deep_water_cards (level, body) VALUES\n" + ",\n".join(rows) + ";\n"


def page():
    total = sum(len(c) for _, _, c in LEVELS)
    sections = ''.join(
        f"<section><h2>{title} <small>{len(cards)} cards</small></h2><ol>"
        + ''.join(f"<li>{html.escape(c)}</li>" for c in cards)
        + "</ol></section>"
        for _, title, cards in LEVELS
    )
    return f"""<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Deep Water cards</title>
<meta name="claude:search" content="A review list of question cards for a one-to-one conversation game, grouped into three levels from light to reflective. A reader scans the numbered questions to approve or flag them. Dark ocean page with simple numbered lists, like a deck of conversation cards.">
<style>
:root{{color-scheme:dark}}*{{box-sizing:border-box}}
body{{margin:0;background:#0a1628;color:#f7e7ce;font:16px/1.55 Georgia,serif}}
header,main{{max-width:760px;margin:0 auto;padding:24px 18px}}
h1{{font-size:36px;line-height:1.05;margin:24px 0 8px}} p{{color:rgba(247,231,206,.7);font-family:system-ui,sans-serif}}
h2{{font-size:24px;margin:32px 0 8px;color:#7fd6cc}} small{{font-size:14px;color:rgba(247,231,206,.5);font-family:system-ui,sans-serif}}
ol{{padding-left:2.2em}} li{{margin:6px 0}}
</style></head><body><header><h1>Deep Water cards</h1>
<p>{total} questions for the 1:1 card game, in three levels. Players can pass any card. Rules used: no names, places, ages, jobs, schools, looks or contact details; reflective, never painful. Tell me numbers to cut or reword.</p></header>
<main>{sections}</main></body></html>"""


if __name__ == '__main__':
    print(sql() if sys.argv[1:] == ['sql'] else page())
