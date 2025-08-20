Rails.application.routes.draw do
  resources :purchases, only: [:new, :create, :index]
  post "purchases/save", to: "purchases#save", as: :save_purchase
  root "purchases#new"
end
