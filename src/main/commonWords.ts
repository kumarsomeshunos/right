/** Words that say nothing about the subject, in English and in Hindi in both ways of writing it. Searching for them would match almost any file. */
export const COMMON_WORDS = new Set(`
a about actually all also am an and any are as at be because been but by can could did do does doing don for from get give
go going good got had has have he her here him his how i if in into is it its just know let like ll make may me might more
much my no not now of ok okay on one or our out please re really right said say see she should so some something tell than
that the their them then there these they thing things think this those to too up us ve very want was we well were what
when where which who why will with would yeah yes you your
aap aapka aapke aapki ab aur bata batao bhi ek ha haan hai hain ho hoga hota hu hum hun ja ka kab kaha kahan kar karna karo
ke ki kis kitna kitne kitni ko koi kuch kya kyu kyun le main matlab me mein mera mere meri mujhe na nahi ne par raha rahe
rahi se tha the theek thi to toh tum tumhara wo woh ya yaar ye yeh
अब आप आपका आपकी आपके इस उस एक और कब कर करना करो का कि की किस कितना कितनी कितने कुछ के को कोई क्या क्यों गया जो तक तुम तो था थी थे
दो न नहीं ने पर बता बताओ बताइए भी मुझे में मेरा मेरी मेरे मैं यह ये रहा रही रहे वह वो से हम हाँ हां है हैं हो होगा होता
`.trim().split(/\s+/))
