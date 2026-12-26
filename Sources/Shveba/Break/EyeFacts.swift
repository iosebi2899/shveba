/// Short, well-established facts about eyes. They come in random order, and none repeats until all have been shown.
enum EyeFacts {
    private static var bag: [String] = []

    static func next() -> String {
        if bag.isEmpty { bag = all.shuffled() }
        return bag.removeLast()
    }

    private static let all = [
        "You normally blink around 15 times a minute. In front of a screen that can fall by half or more, which is why eyes feel dry.",
        "The muscle that focuses your eyes works hardest up close. Looking into the distance lets it relax.",
        "Each blink spreads a fresh layer of tears, made of oil, water and mucus, that keeps your sight clear.",
        "The cornea has no blood vessels. It takes most of its oxygen straight from the air, through your tears.",
        "Six small muscles steer each eye, and both sets work together every time you look around.",
        "Each retina holds more than 100 million light-sensing cells.",
        "Only a tiny spot at the center of your view is truly sharp, about the size of your thumbnail at arm's length.",
        "Your eyes jump about three times a second. The brain hides the blur, so you never notice.",
        "Each eye has a blind spot where the optic nerve leaves it. Your brain fills in the gap.",
        "The image on your retina is upside down. Your brain makes sense of it.",
        "Eyes can take 30 minutes or more to adapt fully to the dark.",
        "Children who spend more time outdoors are less likely to become short-sighted.",
        "Placing your screen slightly below eye level exposes less of the eye, so tears dry more slowly.",
        "Air blowing from a fan or vent toward your face dries your eyes faster.",
        "The lens inside the eye stiffens with age, so most people need reading glasses from their mid-forties.",
        "Smoking raises the risk of cataracts and of losing central vision later in life.",
        "Glaucoma often has no early symptoms. A regular eye exam can catch it in time.",
        "Sunglasses that block UVA and UVB light help protect your eyes, even on cloudy days.",
        "Tired eyes after screen work are uncomfortable, but there is no good evidence that screens damage them for good.",
        "About 1 in 12 men and 1 in 200 women see some colors differently from most people.",
        "At least a billion people live with poor sight that could have been prevented or can still be treated.",
    ]
}
