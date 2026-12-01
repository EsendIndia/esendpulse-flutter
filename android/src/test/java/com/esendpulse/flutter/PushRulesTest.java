package com.esendpulse.flutter;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotEquals;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

import org.junit.Test;

/**
 * The Java copy of the rules the drawing code needs, held to the same cases as
 * test/push_rules_test.dart, PushRulesTest.kt and push-template.test.ts.
 */
public class PushRulesTest {

    private static RichPush push(String kind) {
        RichPush push = new RichPush();
        push.kind = kind;
        push.title = "Title";
        push.body = "Body";
        push.token = "abc";
        return push;
    }

    @Test
    public void theIdIsTheOneDartComputes() {
        assertEquals(96354, PushRules.notificationId("abc"));
        assertEquals(226864464, PushRules.notificationId("abcdef0123456789abcdef0123456789"));
        assertNotEquals(PushRules.notificationId("one"), PushRules.notificationId("two"));
        assertTrue(PushRules.notificationId("anything") >= 0);
    }

    @Test
    public void onlyThreeKindsNeedTheCustomLayout() {
        assertTrue(PushRules.needsCustomLayout(RichPush.CAROUSEL));
        assertTrue(PushRules.needsCustomLayout(RichPush.RATING));
        assertTrue(PushRules.needsCustomLayout(RichPush.PRODUCT));
        assertFalse(PushRules.needsCustomLayout(RichPush.TIMER));
        assertFalse(PushRules.needsCustomLayout(RichPush.INPUT));
    }

    @Test
    public void carouselWrapsInBothDirections() {
        assertEquals(1, PushRules.nextSlide(0, 3, true));
        assertEquals(0, PushRules.nextSlide(2, 3, true));
        assertEquals(2, PushRules.nextSlide(0, 3, false));
        assertEquals(0, PushRules.nextSlide(0, 0, true));
    }

    @Test
    public void countdownEndsOnTheHandsetsOwnClock() {
        assertFalse(PushRules.timerExpired(2000L, 1999L));
        assertTrue(PushRules.timerExpired(2000L, 2000L));
        assertFalse(PushRules.timerExpired(null, Long.MAX_VALUE));
    }

    @Test
    public void onlyTheVisibleSlideIsFetched() {
        RichPush p = push(RichPush.CAROUSEL);
        p.slides = Arrays.asList(
                new RichPush.Slide("https://a/1.png", null, null),
                new RichPush.Slide("https://a/2.png", null, null),
                new RichPush.Slide("https://a/3.png", null, null));
        assertEquals(Arrays.asList("https://a/2.png"), PushRules.imagesToFetch(p, 1, 3));
    }

    @Test
    public void theIconIsAlwaysWorthFetchingButNeverTwice() {
        RichPush p = push(RichPush.BIG_PICTURE);
        p.image = "https://a/big.png";
        p.icon = "https://a/i.png";
        assertEquals(Arrays.asList("https://a/i.png", "https://a/big.png"), PushRules.imagesToFetch(p, 0, 3));
        p.image = "https://a/i.png";
        assertEquals(1, PushRules.imagesToFetch(p, 0, 3).size());
    }

    @Test
    public void productImagesAreCapped() {
        RichPush p = push(RichPush.PRODUCT);
        List<RichPush.Product> products = new ArrayList<>();
        for (int i = 1; i <= 6; i++) products.add(new RichPush.Product("s" + i, null, null, "https://a/" + i + ".png", null));
        p.products = products;
        assertEquals(3, PushRules.imagesToFetch(p, 0, 3).size());
    }

    @Test
    public void theMostSpecificLinkWins() {
        RichPush p = push(RichPush.CAROUSEL);
        p.url = "https://shop/campaign";
        p.slides = Arrays.asList(
                new RichPush.Slide("https://a/1.png", null, "https://shop/slide-one"),
                new RichPush.Slide("https://a/2.png", null, null));
        p.actions = Arrays.asList(
                new RichPush.Action("buy", "Buy", "https://shop/buy"),
                new RichPush.Action("later", "Later", null));
        assertEquals("https://shop/buy", PushRules.linkFor(p, "buy", 0));
        assertEquals("https://shop/campaign", PushRules.linkFor(p, "later", 0));
        assertEquals("https://shop/slide-one", PushRules.linkFor(p, null, 0));
        assertEquals("https://shop/campaign", PushRules.linkFor(p, null, 1));
        assertNull(PushRules.linkFor(push(RichPush.BASIC), null, 0));
    }

    @Test
    public void starsAreClamped() {
        assertEquals(3, PushRules.starCount(0));
        assertEquals(5, PushRules.starCount(99));
        assertEquals(4, PushRules.starCount(4));
    }
}
