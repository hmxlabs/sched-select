import { render, screen } from '@testing-library/react';
import App from './App';
import questions from './db/questions.json';

test('app renders the first question', async () => {
  render(<App />);
  expect(await screen.findByText(questions[0].question)).toBeInTheDocument();
});
